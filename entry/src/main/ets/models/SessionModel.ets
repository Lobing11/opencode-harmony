/**
 * `Model.Ref` from `GET /openapi.json` (`components.schemas.Model.Ref`).
 * Shared by `Session.Info.model` and assistant messages.
 */
export interface SessionModelRef {
  id: string;
  providerID: string;
  variant?: string;
}
