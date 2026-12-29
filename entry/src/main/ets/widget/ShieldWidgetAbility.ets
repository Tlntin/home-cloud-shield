import { Want } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { bindInstance, instance, updateInstance, widgetData, writeFile } from './ShieldState';

export default class ShieldWidgetAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const dir = this.context.filesDir;
    const id = String(want.parameters?.[formInfo.FormParam.IDENTITY_KEY] ?? '');
    const square = Number(want.parameters?.[formInfo.FormParam.DIMENSION_KEY]) === 2;
    const layout = (square ? '2:' : '1:') + util.generateRandomUUID(true);
    const path = instance(dir, id);
    if (path) {
      try {
        if (!fs.accessSync(dir + '/shield_forms')) fs.mkdirSync(dir + '/shield_forms', true);
        writeFile(path, layout);
      } catch (_) { console.warn('ShieldWidget: cannot save instance'); }
    }
    return formBindingData.createFormBindingData(bindInstance(widgetData(dir), id, layout));
  }

  onUpdateForm(id: string): void {
    updateInstance(this.context.filesDir, id);
  }

  onRemoveForm(id: string): void {
    const path = instance(this.context.filesDir, id);
    if (path) {
      try { fs.unlinkSync(path); } catch (_) { /* Already removed. */ }
    }
  }
}
