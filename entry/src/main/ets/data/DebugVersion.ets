import { deviceInfo } from '@kit.BasicServicesKit';
import { BUILD_VERSION, VERSION_CODE, VERSION_NAME } from 'BuildProfile';

// Use the package's generated values before either process starts its async work.
export function debugVersion(): string {
  const app = `versionName=${VERSION_NAME} versionCode=${VERSION_CODE} buildVersion=${BUILD_VERSION}`;
  try {
    return `${app} os=${deviceInfo.distributionOSName} osVersion=${deviceInfo.distributionOSVersion}` +
      ` sdkApiVersion=${deviceInfo.sdkApiVersion} osFullName=${deviceInfo.osFullName}`;
  } catch (_) {
    return `${app} osVersion=unknown`;
  }
}
