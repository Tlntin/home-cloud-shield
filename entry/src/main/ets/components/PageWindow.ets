import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

// The window outlives router pages. Remove only this page's two subscriptions.
export function observePageWindow(context: common.UIAbilityContext, refresh: (win: window.Window) => void): () => void {
  let win: window.Window;
  try {
    win = context.windowStage.getMainWindowSync();
  } catch (_) {
    return () => {};
  }
  let active = true;
  const update = (): void => {
    if (active) {
      refresh(win);
    }
  };
  update();
  try { win.on('avoidAreaChange', update); } catch (_) {}
  try { win.on('windowSizeChange', update); } catch (_) {}
  return () => {
    active = false;
    try { win.off('avoidAreaChange', update); } catch (_) {}
    try { win.off('windowSizeChange', update); } catch (_) {}
  };
}
