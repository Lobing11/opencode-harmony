import { RemoteListResult, RemoteRoot } from './BridgeTypes';

/** Read-only Bridge file API used by RemotePickPage. */
export interface FsGateway {
  listRoots(host: string, port: number, caPath: string, token: string): Promise<RemoteRoot[]>;
  list(host: string, port: number, caPath: string, token: string, root: string, path: string, cursor: string,
    limit: number): Promise<RemoteListResult>;
}
