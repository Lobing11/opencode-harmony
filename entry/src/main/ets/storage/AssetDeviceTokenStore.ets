import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { DeviceTokenStore } from '../store/DeviceStore';

const ALIAS_PREFIX: string = 'bridge_device_token_';
const ERROR_ASSET_NOT_FOUND: number = 24000002;
const ERROR_ASSET_EXISTS: number = 24000003;

/** Stores each paired Bridge device token in Asset Store Kit; never logs tokens. */
export class AssetDeviceTokenStore implements DeviceTokenStore {
  private aliasFor(deviceId: string): string {
    return ALIAS_PREFIX + deviceId;
  }

  async save(deviceId: string, token: string): Promise<void> {
    const attributes: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    attributes.set(asset.Tag.ALIAS, encodeText(this.aliasFor(deviceId)));
    attributes.set(asset.Tag.SECRET, encodeText(token));
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(attributes);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (err.code !== ERROR_ASSET_EXISTS) {
        throw new Error('Failed to save device token (asset error ' + err.code + ')');
      }
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, encodeText(this.aliasFor(deviceId)));
      const update: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      update.set(asset.Tag.SECRET, encodeText(token));
      try {
        await asset.update(query, update);
      } catch (updateError) {
        const updateErr: BusinessError = updateError as BusinessError;
        throw new Error('Failed to update device token (asset error ' + updateErr.code + ')');
      }
    }
  }

  async load(deviceId: string): Promise<string> {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, encodeText(this.aliasFor(deviceId)));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results: Array<asset.AssetMap> = await asset.query(query);
      let index: number = 0;
      while (index < results.length) {
        const secret: asset.Value | undefined = results[index].get(asset.Tag.SECRET);
        if (secret instanceof Uint8Array) {
          return decodeText(secret);
        }
        index += 1;
      }
      return '';
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (err.code === ERROR_ASSET_NOT_FOUND) {
        return '';
      }
      throw new Error('Failed to load device token (asset error ' + err.code + ')');
    }
  }

  async remove(deviceId: string): Promise<void> {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, encodeText(this.aliasFor(deviceId)));
    try {
      await asset.remove(query);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (err.code !== ERROR_ASSET_NOT_FOUND) {
        throw new Error('Failed to remove device token (asset error ' + err.code + ')');
      }
    }
  }
}

function encodeText(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

function decodeText(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(bytes);
}
