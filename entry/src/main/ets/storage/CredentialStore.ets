import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ConfigCredentials } from './ServerConfigStore';

const CREDENTIAL_ALIAS: string = 'opencode_server_password';

// Error codes from @ohos.security.asset.d.ts (API 26):
//   24000002 the asset is not found
//   24000003 the asset already exists (thrown by add when saving twice)
const ERROR_ASSET_NOT_FOUND: number = 24000002;
const ERROR_ASSET_EXISTS: number = 24000003;

/**
 * Stores the server password in Asset Store Kit.
 *
 * The secret is only ever handled here as bytes for the asset APIs; it is
 * never logged and never written to preferences.
 */
export class CredentialStore implements ConfigCredentials {
  async save(password: string): Promise<void> {
    const attributes: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    attributes.set(asset.Tag.ALIAS, encodeText(CREDENTIAL_ALIAS));
    attributes.set(asset.Tag.SECRET, encodeText(password));
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(attributes);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (err.code !== ERROR_ASSET_EXISTS) {
        throw toStorageError('save password', err);
      }
      await this.updateExisting(password);
    }
  }

  async load(): Promise<string> {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, encodeText(CREDENTIAL_ALIAS));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results: Array<asset.AssetMap> = await asset.query(query);
      for (let index = 0; index < results.length; index++) {
        const secret: asset.Value | undefined = results[index].get(asset.Tag.SECRET);
        if (secret instanceof Uint8Array) {
          return decodeText(secret);
        }
      }
      return '';
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (err.code === ERROR_ASSET_NOT_FOUND) {
        return '';
      }
      throw toStorageError('load password', err);
    }
  }

  private async updateExisting(password: string): Promise<void> {
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, encodeText(CREDENTIAL_ALIAS));
    const update: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    update.set(asset.Tag.SECRET, encodeText(password));
    try {
      await asset.update(query, update);
    } catch (error) {
      throw toStorageError('update password', error as BusinessError);
    }
  }
}

function encodeText(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

function decodeText(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(bytes);
}

function toStorageError(action: string, error: BusinessError): Error {
  return new Error(`Failed to ${action} (asset error ${error.code})`);
}
