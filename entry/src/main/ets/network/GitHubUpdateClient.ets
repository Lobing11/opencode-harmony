import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  UpdateClient,
  UPDATE_ERROR_NETWORK,
  UPDATE_ERROR_TIMEOUT,
  UpdateHttpResult,
  UpdateRequest,
  UpdateRequestError
} from '../services/UpdateService';

/** Real UpdateClient over @ohos.net.http; no credentials are ever attached. */
export class GitHubUpdateClient implements UpdateClient {
  async get(request: UpdateRequest): Promise<UpdateHttpResult> {
    const requestObj: http.HttpRequest = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: request.headers,
        connectTimeout: request.timeoutMs,
        readTimeout: request.timeoutMs,
        expectDataType: http.HttpDataType.STRING
      };
      let response: http.HttpResponse;
      try {
        response = await requestObj.request(request.url, options);
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        const code: number = typeof err.code === 'number' ? err.code : -1;
        const message: string = typeof err.message === 'string' ? err.message.toLowerCase() : '';
        if (code === 2300028 || message.indexOf('timeout') >= 0 || message.indexOf('timed out') >= 0) {
          throw new UpdateRequestError(UPDATE_ERROR_TIMEOUT, 'Update check timed out');
        }
        throw new UpdateRequestError(UPDATE_ERROR_NETWORK, 'Update check network failure');
      }
      const body: string = typeof response.result === 'string' ? response.result : '';
      const result: UpdateHttpResult = { status: response.responseCode, body: body };
      return result;
    } finally {
      requestObj.destroy();
    }
  }
}
