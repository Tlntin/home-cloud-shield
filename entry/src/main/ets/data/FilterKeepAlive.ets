import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { VPN_BUNDLE_NAME, VPN_MODULE_NAME, PersistState } from './VpnConfig';
import { media } from '@kit.MediaKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { audio } from '@kit.AudioKit';
import { geoLocationManager } from '@kit.LocationKit';

// DATA_TRANSFER keep-alive progress refresh. The system cancels the task if the
// progress isn't updated for 10 minutes; once a minute leaves ample margin.
const DATA_TRANSFER_PROGRESS_INTERVAL_MS = 60000;

export function keepAliveModes(audioEnabled: boolean, location: boolean, transfer: boolean): Array<string> {
  const list: Array<string> = [];
  if (audioEnabled) {
    list.push('audioPlayback');
  }
  if (location) {
    list.push('location');
  }
  if (transfer) {
    list.push('dataTransfer');
  }
  return list;
}

export function keepAliveSummary(active: boolean, modes: string[], labelFor: (key: string) => string): string {
  if (modes.length === 0) return labelFor('keepAliveOffStatus');
  const label = modes.map((mode: string) =>
    labelFor(mode === 'audioPlayback' ? 'audioMode' : mode === 'location' ? 'locationMode' : 'dataTransferMode')
  ).join(' + ');
  return (active ? labelFor('keepAliveActivePrefix') : labelFor('keepAliveArmedPrefix')) + ': ' + label;
}

interface KeepAliveView {
  status: (running: boolean, text: string) => void;
  log: (line: string) => void;
  label: (key: string) => string;
  counts: () => string;
}

// A card can start the task before a WindowStage exists. The process owns
// the player, task id and listeners. Pages only observe them while mounted.
class FilterKeepAlive {
  private context?: common.UIAbilityContext;
  private view?: KeepAliveView;
  private keepAliveRunning: boolean = false;
  private text: string = '';
  private audioKeepAliveEnabled: boolean = false;
  private locationKeepAliveEnabled: boolean = false;
  private dataTransferKeepAliveEnabled: boolean = false;
  continuousTaskId: number = -1;
  // DATA_TRANSFER keep-alive: the system cancels the task unless its live-view
  // progress notification is refreshed (first update within 10 min), so a timer
  // republishes it on the notification id returned by startBackgroundRunning.
  private dataTransferNotificationId: number = -1;
  private dataTransferTimer: number = -1;
  private dataTransferTick: number = 0;
  private continuousTaskListenersOn: boolean = false;
  private avPlayer?: media.AVPlayer;
  private audioRelease?: Promise<void>;
  private audioSessionManager?: audio.AudioSessionManager;
  private locationListening: boolean = false;

  attach(view?: KeepAliveView): void {
    this.view = view;
    if (view && this.continuousTaskId >= 0) view.status(this.keepAliveRunning, this.text);
  }

  private set keepAliveStatusText(text: string) {
    this.text = text;
    this.view?.status(this.keepAliveRunning, text);
  }

  private t(key: string): string {
    if (this.view) return this.view.label(key);
    try { return this.getHostContext().resourceManager.getStringByNameSync(key); } catch (_) { return key; }
  }

  private appendDebugLog(line: string): void {
    if (this.view) this.view.log(line);
    else console.info(line);
  }

  private getHostContext(): common.UIAbilityContext {
    if (!this.context) throw new Error('Missing keep-alive context');
    return this.context;
  }

  private dataTransferNotifyText(): string {
    return this.view?.counts() ?? this.t('running');
  }

  private errorMessage(err: Object): string {
    try {
      const msg = (err as Error).message;
      if (msg.length > 0) {
        return msg;
      }
    } catch (_) {
    }

    try {
      return JSON.stringify(err);
    } catch (_) {
      return `${err}`;
    }
  }

  // A stage-model WantAgent needs the bare ability name for notification taps.
  buildKeepAliveWantAgentInfo(): wantAgent.WantAgentInfo {
    return {
      wants: [{
        bundleName: VPN_BUNDLE_NAME,
        moduleName: VPN_MODULE_NAME,
        abilityName: 'EntryAbility',
      }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
  }

  private activateAudioMixMode(): void {
    try {
      if (this.audioSessionManager === undefined) {
        const audioManager = audio.getAudioManager();
        this.audioSessionManager = audioManager.getSessionManager();
      }
      const sessionManager: audio.AudioSessionManager | undefined = this.audioSessionManager;
      if (sessionManager === undefined) {
        return;
      }
      const strategy: audio.AudioSessionStrategy = {
        concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_MIX_WITH_OTHERS
      };
      sessionManager.activateAudioSession(strategy).catch(() => {
      });
    } catch (_) {
    }
  }

  private deactivateAudioSession(): void {
    try {
      const sessionManager: audio.AudioSessionManager | undefined = this.audioSessionManager;
      if (sessionManager !== undefined) {
        sessionManager.deactivateAudioSession();
      }
    } catch (_) {
    }
  }

  private publishDataTransferProgress(): void {
    if (this.dataTransferNotificationId < 0) {
      return;
    }
    // There is no real "download" — the bar just keeps advancing so the system
    // sees a live, updating transfer task.
    this.dataTransferTick = (this.dataTransferTick + 1) % 100;
    const template: notificationManager.NotificationTemplate = {
      name: 'downloadTemplate',
      data: {
        title: this.t('dataTransferNotifyTitle'),
        fileName: this.dataTransferNotifyText(),
        progressValue: this.dataTransferTick,
      }
    };
    const request: notificationManager.NotificationRequest = {
      id: this.dataTransferNotificationId,
      notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
        systemLiveView: {
          typeCode: 8,
          title: this.t('dataTransferNotifyTitle'),
          text: this.dataTransferNotifyText(),
        }
      },
      template: template,
    };
    notificationManager.publish(request).catch((err: BusinessError) => {
      this.appendDebugLog(`==/vpn_ui/data_transfer_publish_error/ ${this.errorMessage(err)}`);
    });
  }

  private startDataTransferProgress(notificationId: number): void {
    this.stopDataTransferProgress();
    this.dataTransferNotificationId = notificationId;
    this.dataTransferTick = 0;
    this.publishDataTransferProgress();
    this.dataTransferTimer = setInterval(() => {
      this.publishDataTransferProgress();
    }, DATA_TRANSFER_PROGRESS_INTERVAL_MS);
    this.appendDebugLog(`==/vpn_ui/data_transfer_started/ notificationId=${notificationId}`);
  }

  private stopDataTransferProgress(): void {
    if (this.dataTransferTimer >= 0) {
      clearInterval(this.dataTransferTimer);
      this.dataTransferTimer = -1;
    }
    this.dataTransferNotificationId = -1;
  }

  // The system may cancel or suspend a continuous task on its own (e.g. a
  // DATA_TRANSFER task whose throughput is too low, or audio that isn't
  // playing). Registering the suspend listener makes the system suspend the
  // task first instead of cancelling it outright; either way, reflect it in the
  // UI so the keep-alive state shown isn't stale.
  private registerContinuousTaskListeners(): void {
    if (this.continuousTaskListenersOn) {
      return;
    }
    try {
      backgroundTaskManager.on('continuousTaskCancel', (info: backgroundTaskManager.ContinuousTaskCancelInfo) => {
        this.appendDebugLog(`==/vpn_ui/keepalive_cancelled/ id=${info.id} reason=${info.reason}`);
        if (info.id !== this.continuousTaskId) {
          return;
        }
        this.continuousTaskId = -1;
        this.keepAliveRunning = false;
        this.stopDataTransferProgress();
        this.stopLocationPolling();
        void this.stopSilentAudioPlayback();
        this.keepAliveStatusText = this.t('keepAliveCancelledBySystem');
      });
      backgroundTaskManager.on('continuousTaskSuspend', (info: backgroundTaskManager.ContinuousTaskSuspendInfo) => {
        this.appendDebugLog(`==/vpn_ui/keepalive_suspend/ id=${info.continuousTaskId} suspended=${info.suspendState} reason=${info.suspendReason}`);
      });
      backgroundTaskManager.on('continuousTaskActive', (info: backgroundTaskManager.ContinuousTaskActiveInfo) => {
        this.appendDebugLog(`==/vpn_ui/keepalive_active/ id=${info.id}`);
      });
      this.continuousTaskListenersOn = true;
    } catch (err) {
      this.appendDebugLog(`==/vpn_ui/keepalive_listener_error/ ${this.errorMessage(err)}`);
    }
  }

  private async startLocationPolling(): Promise<void> {
    if (this.locationListening) {
      return;
    }
    try {
      const request: geoLocationManager.LocationRequest = {
        priority: geoLocationManager.LocationRequestPriority.LOW_POWER,
        scenario: geoLocationManager.LocationRequestScenario.UNSET,
        timeInterval: 60,
        distanceInterval: 0,
        maxAccuracy: 0
      };
      // Keep the low-power request, without opening a log file on every fix.
      geoLocationManager.on('locationChange', request, (_location: geoLocationManager.Location) => {});
      this.locationListening = true;
      this.appendDebugLog('==/vpn_ui/location_keepalive_started/');
    } catch (err) {
      this.appendDebugLog(`==/vpn_ui/location_keepalive_error/ ${this.errorMessage(err)}`);
    }
  }

  private stopLocationPolling(): void {
    if (!this.locationListening) {
      return;
    }
    try {
      geoLocationManager.off('locationChange');
    } catch (_) {
    }
    this.locationListening = false;
    this.appendDebugLog('==/vpn_ui/location_keepalive_stopped/');
  }

  async start(context: common.UIAbilityContext, state: PersistState): Promise<void> {
    this.context = context;
    this.audioKeepAliveEnabled = state.audioKeepAliveEnabled ?? state.keepAliveEnabled ?? true;
    this.locationKeepAliveEnabled = !!state.locationKeepAliveEnabled;
    this.dataTransferKeepAliveEnabled = !!state.dataTransferKeepAliveEnabled;
    const modeList: Array<string> = keepAliveModes(this.audioKeepAliveEnabled, this.locationKeepAliveEnabled,
      this.dataTransferKeepAliveEnabled);
    if (this.continuousTaskId >= 0) {
      this.keepAliveRunning = true;
      this.keepAliveStatusText = keepAliveSummary(true, modeList, (key: string) => this.t(key));
      return;
    }

    if (modeList.length === 0) {
      this.keepAliveRunning = false;
      this.keepAliveStatusText = this.t('keepAliveOffStatus');
      return;
    }

    try {
      const wantAgentObj: WantAgent = await wantAgent.getWantAgent(this.buildKeepAliveWantAgentInfo());
      const taskInfo: backgroundTaskManager.ContinuousTaskNotification =
        await backgroundTaskManager.startBackgroundRunning(this.getHostContext(), modeList, wantAgentObj);
      if (taskInfo.continuousTaskId === undefined) {
        this.keepAliveRunning = false;
        this.keepAliveStatusText = this.t('keepAliveStartFailed');
        return;
      }
      this.continuousTaskId = taskInfo.continuousTaskId;
      this.registerContinuousTaskListeners();
      if (this.dataTransferKeepAliveEnabled) {
        // With several modes the returned notificationId is the data-transfer
        // one (the others share a merged notification).
        this.startDataTransferProgress(taskInfo.notificationId);
      }
      if (this.audioKeepAliveEnabled) {
        await this.startSilentAudioPlayback();
      }
      if (this.continuousTaskId !== taskInfo.continuousTaskId) {
        return;
      }
      if (this.locationKeepAliveEnabled) {
        await this.startLocationPolling();
      }
      if (this.continuousTaskId !== taskInfo.continuousTaskId) {
        return;
      }
      this.keepAliveRunning = true;
      this.keepAliveStatusText = keepAliveSummary(true, modeList, (key: string) => this.t(key));
      this.appendDebugLog(`==/vpn_ui/keepalive_started/ id=${this.continuousTaskId}`);
    } catch (err) {
      this.keepAliveRunning = false;
      this.keepAliveStatusText = `${this.t('keepAliveErrorPrefix')}: ${this.errorMessage(err)}`;
      this.appendDebugLog(`==/vpn_ui/keepalive_error/ ${this.keepAliveStatusText}`);
    }
  }

  async stop(notify: boolean): Promise<void> {
    const wasActive = this.continuousTaskId >= 0;
    this.continuousTaskId = -1;
    this.keepAliveRunning = false;
    this.stopDataTransferProgress();
    this.stopLocationPolling();
    await this.stopSilentAudioPlayback();
    if (wasActive) {
      try {
        await backgroundTaskManager.stopBackgroundRunning(this.getHostContext());
        this.appendDebugLog('==/vpn_ui/keepalive_stopped/');
      } catch (err) {
        this.appendDebugLog(`==/vpn_ui/keepalive_stop_error/ ${this.errorMessage(err)}`);
      }
    }
    if (notify) this.keepAliveStatusText = this.t('keepAliveOffStatus');
    else this.view?.status(false, this.text);
  }

  private async startSilentAudioPlayback(): Promise<void> {
    const owner = this.continuousTaskId;
    try {
      if (this.avPlayer !== undefined || this.audioRelease !== undefined) {
        await this.stopSilentAudioPlayback();
      }
      if (owner < 0 || owner !== this.continuousTaskId) {
        return;
      }
      this.activateAudioMixMode();
      const player: media.AVPlayer = await media.createAVPlayer();
      if (owner !== this.continuousTaskId) {
        await player.release();
        return;
      }
      this.avPlayer = player;
      player.on('stateChange', (state: string) => {
        if (this.avPlayer !== player || owner !== this.continuousTaskId) {
          return;
        }
        if (state === 'initialized') {
          player.audioRendererInfo = {
            usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
            rendererFlags: 0
          };
          player.prepare();
        } else if (state === 'prepared') {
          player.loop = true;
          player.setVolume(0);
          player.play();
        } else if (state === 'paused') {
          player.play();
        } else if (state === 'error') {
          this.appendDebugLog('==/vpn_ui/audio_restart/');
          void this.restartSilentAudio();
        }
      });
      const context = this.getHostContext();
      const rawFd = context.resourceManager.getRawFdSync('silence.wav');
      player.fdSrc = { fd: rawFd.fd, offset: rawFd.offset, length: rawFd.length };
    } catch (err) {
      if (owner === this.continuousTaskId) {
        this.keepAliveStatusText = `Silent audio failed: ${this.errorMessage(err)}`;
        await this.stopSilentAudioPlayback();
      }
    }
  }

  private async restartSilentAudio(): Promise<void> {
    const owner = this.continuousTaskId;
    await this.stopSilentAudioPlayback();
    if (owner === this.continuousTaskId && this.keepAliveRunning && this.audioKeepAliveEnabled) {
      await this.startSilentAudioPlayback();
    }
  }

  private async stopSilentAudioPlayback(): Promise<void> {
    if (this.audioRelease !== undefined) {
      return this.audioRelease;
    }
    const player = this.avPlayer;
    this.avPlayer = undefined;
    this.deactivateAudioSession();
    if (player === undefined) {
      return;
    }
    // ResourceManager closes raw files by name. Do not reopen silence.wav
    // until the previous player's asynchronous release and close have finished.
    this.audioRelease = this.releaseSilentPlayer(player);
    try {
      await this.audioRelease;
    } finally {
      this.audioRelease = undefined;
    }
  }

  private async releaseSilentPlayer(player: media.AVPlayer): Promise<void> {
    try {
      player.off('stateChange');
    } catch (_) {
    }
    try {
      await player.release();
    } catch (_) {
    }
    try {
      this.getHostContext().resourceManager.closeRawFdSync('silence.wav');
    } catch (_) {
    }
  }

}

export const filterKeepAlive = new FilterKeepAlive();
