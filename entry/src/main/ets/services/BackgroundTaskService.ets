// DEBUG-ONLY (V1.1 Sprint 1 PoC): referenced only by the unregistered PoC pages; not used by release entry points.
import { common, Want, WantAgent, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'FilePickerPoc';

export interface NotificationEnableResult {
  enabledBefore: boolean;
  enabledAfter: boolean;
  errorCode: number;
  errorMessage: string;
}

export interface ContinuousTaskResult {
  started: boolean;
  errorCode: number;
  errorMessage: string;
}

function errorCodeOf(error: Object): number {
  const err: BusinessError = error as BusinessError;
  return typeof err.code === 'number' ? err.code : -1;
}

function errorMessageOf(error: Object): string {
  const err: BusinessError = error as BusinessError;
  return typeof err.message === 'string' ? err.message : String(error);
}

export async function isNotificationEnabled(): Promise<boolean> {
  try {
    return await notificationManager.isNotificationEnabled();
  } catch (error) {
    hilog.error(DOMAIN, TAG, 'BG_NOTIF_STATE_FAILED %{public}s', `code=${errorCodeOf(error as Object)} msg=${errorMessageOf(error as Object)}`);
    return false;
  }
}

/**
 * V1.1-04 PoC: checks notification permission and requests it through the
 * system dialog when not yet enabled. A continuous DATA_TRANSFER task shows a
 * system notification, so the permission is a prerequisite.
 */
export async function ensureNotificationPermission(context: common.UIAbilityContext): Promise<NotificationEnableResult> {
  const before: boolean = await isNotificationEnabled();
  if (before) {
    return { enabledBefore: true, enabledAfter: true, errorCode: 0, errorMessage: '' };
  }
  try {
    await notificationManager.requestEnableNotification(context);
    const after: boolean = await isNotificationEnabled();
    return { enabledBefore: false, enabledAfter: after, errorCode: 0, errorMessage: '' };
  } catch (error) {
    const after: boolean = await isNotificationEnabled();
    return {
      enabledBefore: false,
      enabledAfter: after,
      errorCode: errorCodeOf(error as Object),
      errorMessage: errorMessageOf(error as Object)
    };
  }
}

/**
 * Requests a continuous background task of type DATA_TRANSFER for the current
 * UIAbility. Requires ohos.permission.KEEP_BACKGROUND_RUNNING and
 * backgroundModes: ["dataTransfer"] in module.json5.
 */
export async function startDataTransferContinuousTask(context: common.UIAbilityContext): Promise<ContinuousTaskResult> {
  try {
    const target: Want = {
      bundleName: context.abilityInfo.bundleName,
      abilityName: context.abilityInfo.name
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [target],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent: WantAgent = await wantAgent.getWantAgent(info);
    await backgroundTaskManager.startBackgroundRunning(context, backgroundTaskManager.BackgroundMode.DATA_TRANSFER, agent);
    hilog.info(DOMAIN, TAG, '%{public}s', 'BG_TASK_START_API_OK mode=DATA_TRANSFER');
    return { started: true, errorCode: 0, errorMessage: '' };
  } catch (error) {
    return {
      started: false,
      errorCode: errorCodeOf(error as Object),
      errorMessage: errorMessageOf(error as Object)
    };
  }
}

export async function stopDataTransferContinuousTask(context: common.UIAbilityContext): Promise<void> {
  await backgroundTaskManager.stopBackgroundRunning(context);
}
