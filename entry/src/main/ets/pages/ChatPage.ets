import { common } from '@kit.AbilityKit';
import { OpenCodeError, OpenCodeErrorKind, serverDetailOf } from '../network/OpenCodeError';
import { SseFrame } from '../network/SseParser';
import { EventStreamConnection, EventStreamListener } from '../network/EventStreamClient';
import { assistantMessageText, assistantToolParts, Message, MessageToolPart } from '../models/Message';
import {
  EVENT_SERVER_CONNECTED,
  EVENT_SESSION_EXECUTION_FAILED,
  EVENT_SESSION_EXECUTION_INTERRUPTED,
  EVENT_SESSION_EXECUTION_STARTED,
  EVENT_SESSION_EXECUTION_SUCCEEDED,
  EVENT_SESSION_IDLE,
  EVENT_SESSION_RETRY_SCHEDULED,
  EVENT_SESSION_STEP_ENDED,
  EVENT_SESSION_STEP_FAILED,
  EVENT_SESSION_STEP_STARTED,
  EVENT_SESSION_TEXT_DELTA,
  EVENT_SESSION_TEXT_ENDED,
  EVENT_SESSION_TEXT_STARTED,
  EVENT_SESSION_TOOL_CALLED,
  EVENT_SESSION_TOOL_FAILED,
  EVENT_SESSION_TOOL_INPUT_STARTED,
  EVENT_SESSION_TOOL_SUCCESS,
  eventErrorMessage,
  eventSessionID,
  parseServerEvent,
  ServerEvent,
  SessionStructuredError,
  ToolContentPart
} from '../models/ServerEvent';
import { ChatService } from '../services/ChatService';
import { ServerConfigStore, StoredServerConfig } from '../storage/ServerConfigStore';
import { ServerPreferences } from '../storage/ServerPreferences';
import { CredentialStore } from '../storage/CredentialStore';
import { errorMessageFor } from '../utils/ErrorMessages';
import { MarkdownView } from '../components/MarkdownView';

export interface ChatPageParams {
  sessionID: string;
  sessionTitle: string;
}

interface BubbleParams {
  isUser: boolean;
  text: string;
  isStreaming: boolean;
}

interface ToolCardView {
  id: string;
  name: string;
  status: string;
  detail: string;
}

enum StreamState {
  Connecting = 'connecting',
  Reconnecting = 'reconnecting',
  Connected = 'connected',
  Disconnected = 'disconnected'
}

function truncateText(text: string, maxLength: number): string {
  if (text.length <= maxLength) {
    return text;
  }
  return text.substring(0, maxLength) + '…';
}

function looksLikeMarkdown(text: string): boolean {
  if (text.length === 0) {
    return false;
  }
  return text.indexOf(String.fromCharCode(96)) >= 0 ||
    text.indexOf('**') >= 0 ||
    text.indexOf('##') >= 0 ||
    text.startsWith('# ') ||
    text.indexOf('\n- ') >= 0 ||
    text.indexOf('\n1. ') >= 0 ||
    text.indexOf('\n> ') >= 0 ||
    text.indexOf('|') >= 0 ||
    text.indexOf('](' ) >= 0;
}

/**
 * M4 聊天页（NavDestination）：
 * - GET /api/session/{id}/message 加载最新消息（倒序请求后反转成时间顺序）
 * - GET /api/event 订阅 SSE；session.text.started/delta/ended 更新流式气泡
 * - session.tool.* 事件驱动工具调用卡片；历史消息里的 tool part 同样呈现
 * - session.execution.succeeded/failed/interrupted 结束并展示完成摘要/结构化错误/中断原因
 * - 完成后的助手消息用 MarkdownView（ArkWeb + markdown-it）渲染，流式期间保持原生气泡
 * - 断流/错误时明确展示状态，不把界面卡在“生成中”；页面销毁时释放流
 */
@ComponentV2
export struct ChatPage {
  @Local sessionID: string = '';
  @Local sessionTitle: string = '';
  @Local messages: Message[] = [];
  @Local isLoading: boolean = true;
  @Local loadError: boolean = false;
  @Local loadErrorKind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
  @Local loadErrorStatusCode: number = 0;
  @Local loadErrorDetail: string = '';
  @Local streamState: StreamState = StreamState.Connecting;
  @Local streamHasError: boolean = false;
  @Local streamErrorKind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
  @Local streamErrorStatusCode: number = 0;
  @Local streamErrorDetail: string = '';
  @Local reconnectAttempt: number = 0;
  @Local reconnectDelayMs: number = 0;
  @Local isSending: boolean = false;
  @Local isGenerating: boolean = false;
  @Local streamingMessageID: string = '';
  @Local streamingText: string = '';
  @Local streamingTools: ToolCardView[] = [];
  @Local hasPendingUser: boolean = false;
  @Local pendingUserText: string = '';
  @Local inputText: string = '';
  @Local sendError: boolean = false;
  @Local sendErrorKind: OpenCodeErrorKind = OpenCodeErrorKind.Unknown;
  @Local sendErrorStatusCode: number = 0;
  @Local sendErrorDetail: string = '';
  @Local generationFailed: boolean = false;
  @Local generationMessage: string = '';
  @Local generationErrorType: string = '';
  @Local generationErrorStatus: number = 0;
  @Local generationErrorRetryAfterMs: number = -1;
  @Local generationErrorBody: string = '';
  @Local generationInterrupted: boolean = false;
  @Local generationInterruptionReason: string = '';
  @Local retryAttempt: number = 0;
  @Local retryMessage: string = '';
  @Local completionVisible: boolean = false;
  @Local completionFinish: string = '';
  @Local completionInputTokens: number = -1;
  @Local completionOutputTokens: number = -1;
  private pathStack: NavPathStack = new NavPathStack();
  private context: common.Context | undefined = undefined;
  private chatService: ChatService | undefined = undefined;
  private streamConnection: EventStreamConnection | undefined = undefined;
  private scroller: Scroller = new Scroller();
  private isReady: boolean = false;
  private isShown: boolean = false;
  private hasStarted: boolean = false;
  private isDisposed: boolean = false;
  private scrollTimer: number = -1;

  aboutToAppear(): void {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    this.context = context;
  }

  aboutToDisappear(): void {
    this.isDisposed = true;
    if (this.scrollTimer !== -1) {
      clearTimeout(this.scrollTimer);
      this.scrollTimer = -1;
    }
    this.stopStream();
  }

  private setupFromContext(ctx: NavDestinationContext): void {
    this.pathStack = ctx.pathStack;
    const params: ChatPageParams | undefined = ctx.pathInfo.param as ChatPageParams | undefined;
    if (params !== undefined && params !== null) {
      if (typeof params.sessionID === 'string') {
        this.sessionID = params.sessionID;
      }
      if (typeof params.sessionTitle === 'string') {
        this.sessionTitle = params.sessionTitle;
      }
    }
    this.isReady = true;
    if (this.isShown) {
      this.onPageShown();
    }
  }

  private handleShown(): void {
    this.isShown = true;
    if (this.isReady) {
      this.onPageShown();
    }
  }

  private onPageShown(): void {
    if (this.isLoading && this.hasStarted) {
      return;
    }
    if (this.sessionID.length === 0) {
      this.isLoading = false;
      this.loadError = true;
      this.loadErrorKind = OpenCodeErrorKind.InvalidRequest;
      this.loadErrorStatusCode = 0;
      return;
    }
    if (!this.hasStarted) {
      this.hasStarted = true;
      this.connectAndLoad();
      return;
    }
    if (this.streamState === StreamState.Disconnected) {
      this.reconnectStream();
    } else if (this.streamState === StreamState.Connected) {
      this.refreshMessagesSilently();
    }
  }

  private async loadServerConfig(): Promise<StoredServerConfig> {
    const context: common.Context | undefined = this.context;
    if (context === undefined) {
      throw new OpenCodeError(OpenCodeErrorKind.Config, 'Missing application context');
    }
    const store: ServerConfigStore = new ServerConfigStore(new ServerPreferences(context), new CredentialStore());
    return await store.load();
  }

  private async connectAndLoad(): Promise<void> {
    this.isLoading = true;
    this.loadError = false;
    this.loadErrorDetail = '';
    this.streamState = StreamState.Connecting;
    this.streamHasError = false;
    try {
      const config: StoredServerConfig = await this.loadServerConfig();
      if (config.address.length === 0 || config.password.length === 0) {
        throw new OpenCodeError(OpenCodeErrorKind.Config, 'Server is not configured');
      }
      const service: ChatService = ChatService.forServer(config.address, config.port, config.password);
      this.chatService = service;
      this.startEventStream(service);
      const loaded: Message[] = await service.listMessages(this.sessionID);
      if (this.isDisposed) {
        return;
      }
      this.applyLoadedMessages(loaded);
      this.hasPendingUser = false;
      this.pendingUserText = '';
      if (!this.isGenerating) {
        this.streamingMessageID = '';
        this.streamingText = '';
        this.streamingTools = [];
      }
      this.isLoading = false;
      this.requestScroll();
    } catch (error) {
      if (this.isDisposed) {
        return;
      }
      this.isLoading = false;
      this.setLoadError(error);
    }
  }

  private startEventStream(service: ChatService): void {
    this.stopStream();
    if (this.isDisposed) {
      return;
    }
    this.streamState = StreamState.Connecting;
    this.streamHasError = false;
    this.streamErrorDetail = '';
    this.reconnectAttempt = 0;
    this.reconnectDelayMs = 0;
    const listener: EventStreamListener = {
      onEvent: (frame: SseFrame): void => {
        this.handleFrame(frame);
      },
      onReconnecting: (attempt: number, delayMs: number, kind: OpenCodeErrorKind, statusCode: number): void => {
        this.handleReconnecting(attempt, delayMs, kind, statusCode);
      },
      onError: (error: OpenCodeError): void => {
        this.handleStreamError(error);
      }
    };
    this.streamConnection = service.openEvents(listener);
  }

  private stopStream(): void {
    const connection: EventStreamConnection | undefined = this.streamConnection;
    this.streamConnection = undefined;
    if (connection !== undefined) {
      connection.stop();
    }
  }

  private reconnectStream(): void {
    const service: ChatService | undefined = this.chatService;
    if (service === undefined) {
      this.connectAndLoad();
      return;
    }
    this.startEventStream(service);
    this.refreshMessagesSilently();
  }

  private handleFrame(frame: SseFrame): void {
    if (this.isDisposed) {
      return;
    }
    const event: ServerEvent | undefined = parseServerEvent(frame.data);
    if (event === undefined) {
      return;
    }
    if (event.type === EVENT_SERVER_CONNECTED) {
      const wasReconnecting: boolean = this.streamState === StreamState.Reconnecting;
      this.streamState = StreamState.Connected;
      this.streamHasError = false;
      this.streamErrorDetail = '';
      this.reconnectAttempt = 0;
      this.reconnectDelayMs = 0;
      if (wasReconnecting) {
        this.sendError = false;
        this.sendErrorDetail = '';
        this.refreshMessagesSilently();
      }
      return;
    }
    if (eventSessionID(event) !== this.sessionID) {
      return;
    }
    if (this.streamState !== StreamState.Connected) {
      this.streamState = StreamState.Connected;
      this.streamHasError = false;
    }
    switch (event.type) {
      case EVENT_SESSION_EXECUTION_STARTED:
        this.isGenerating = true;
        this.clearGenerationNotice();
        this.requestScroll();
        break;
      case EVENT_SESSION_STEP_STARTED:
        this.handleStepStarted(event);
        break;
      case EVENT_SESSION_STEP_ENDED:
        this.handleStepEnded(event);
        break;
      case EVENT_SESSION_STEP_FAILED:
        this.handleStepFailed(event);
        break;
      case EVENT_SESSION_RETRY_SCHEDULED:
        this.handleRetryScheduled(event);
        break;
      case EVENT_SESSION_TOOL_INPUT_STARTED:
        this.handleToolInputStarted(event);
        break;
      case EVENT_SESSION_TOOL_CALLED:
        this.handleToolCalled(event);
        break;
      case EVENT_SESSION_TOOL_SUCCESS:
        this.handleToolSuccess(event);
        break;
      case EVENT_SESSION_TOOL_FAILED:
        this.handleToolFailed(event);
        break;
      case EVENT_SESSION_TEXT_STARTED:
        this.handleTextStarted(event);
        break;
      case EVENT_SESSION_TEXT_DELTA:
        this.handleTextDelta(event);
        break;
      case EVENT_SESSION_TEXT_ENDED:
        this.handleTextEnded(event);
        break;
      case EVENT_SESSION_EXECUTION_SUCCEEDED:
        this.handleExecutionSucceeded();
        break;
      case EVENT_SESSION_EXECUTION_FAILED:
        this.handleExecutionFailed(event);
        break;
      case EVENT_SESSION_EXECUTION_INTERRUPTED:
        this.handleExecutionInterrupted(event);
        break;
      case EVENT_SESSION_IDLE:
        if (this.isGenerating) {
          this.handleExecutionSucceeded();
        }
        break;
      default:
        break;
    }
  }

  private handleStepStarted(event: ServerEvent): void {
    const messageID: string = this.assistantMessageIDOf(event);
    if (messageID.length > 0 && this.streamingMessageID !== messageID) {
      this.streamingMessageID = messageID;
      this.streamingText = '';
    }
    this.isGenerating = true;
    this.generationFailed = false;
    this.generationMessage = '';
    this.generationErrorType = '';
    this.generationErrorStatus = 0;
    this.generationErrorRetryAfterMs = -1;
    this.generationErrorBody = '';
    this.retryAttempt = 0;
    this.retryMessage = '';
    this.requestScroll();
  }

  private handleStepEnded(event: ServerEvent): void {
    const data = event.data;
    if (data === undefined || data === null) {
      return;
    }
    if (typeof data.finish === 'string' && data.finish.length > 0) {
      this.completionFinish = data.finish;
    }
    const tokens = data.tokens;
    if (tokens !== undefined && tokens !== null) {
      if (typeof tokens.input === 'number') {
        this.completionInputTokens = this.completionInputTokens < 0
          ? tokens.input
          : this.completionInputTokens + tokens.input;
      }
      if (typeof tokens.output === 'number') {
        this.completionOutputTokens = this.completionOutputTokens < 0
          ? tokens.output
          : this.completionOutputTokens + tokens.output;
      }
    }
  }

  private handleStepFailed(event: ServerEvent): void {
    const data = event.data;
    const error: SessionStructuredError | undefined =
      data !== undefined && data !== null ? data.error : undefined;
    this.applyGenerationError(error, eventErrorMessage(event));
  }

  private handleRetryScheduled(event: ServerEvent): void {
    const data = event.data;
    if (data !== undefined && data !== null && typeof data.attempt === 'number') {
      this.retryAttempt = data.attempt;
    } else {
      this.retryAttempt += 1;
    }
    this.retryMessage = eventErrorMessage(event);
    this.generationFailed = false;
    this.generationMessage = '';
  }

  private handleToolInputStarted(event: ServerEvent): void {
    const data = event.data;
    if (data === undefined || data === null) {
      return;
    }
    const toolID: string = typeof data.id === 'string' ? data.id : '';
    if (toolID.length === 0) {
      return;
    }
    const toolName: string = typeof data.name === 'string' ? data.name : '';
    this.upsertStreamingTool(toolID, toolName, 'running', '');
    this.isGenerating = true;
    this.requestScroll();
  }

  private handleToolCalled(event: ServerEvent): void {
    const data = event.data;
    if (data === undefined || data === null) {
      return;
    }
    const toolID: string = typeof data.id === 'string' ? data.id : '';
    if (toolID.length === 0) {
      return;
    }
    const detail: string = this.summarizeToolInput(data.input);
    this.upsertStreamingTool(toolID, '', 'running', detail);
    this.requestScroll();
  }

  private handleToolSuccess(event: ServerEvent): void {
    const data = event.data;
    if (data === undefined || data === null) {
      return;
    }
    const toolID: string = typeof data.id === 'string' ? data.id : '';
    if (toolID.length === 0) {
      return;
    }
    const detail: string = this.summarizeToolContent(data.content);
    this.upsertStreamingTool(toolID, '', 'completed', detail);
    this.requestScroll();
  }

  private handleToolFailed(event: ServerEvent): void {
    const data = event.data;
    if (data === undefined || data === null) {
      return;
    }
    const toolID: string = typeof data.id === 'string' ? data.id : '';
    if (toolID.length === 0) {
      return;
    }
    const detail: string = eventErrorMessage(event);
    this.upsertStreamingTool(toolID, '', 'error', detail);
    this.requestScroll();
  }

  private handleExecutionSucceeded(): void {
    this.isGenerating = false;
    this.generationFailed = false;
    this.generationMessage = '';
    this.generationErrorType = '';
    this.generationErrorStatus = 0;
    this.generationErrorRetryAfterMs = -1;
    this.generationErrorBody = '';
    this.generationInterrupted = false;
    this.generationInterruptionReason = '';
    this.retryAttempt = 0;
    this.retryMessage = '';
    if (this.completionFinish.length === 0) {
      this.completionFinish = 'stop';
    }
    this.completionVisible = true;
    this.requestScroll();
    this.refreshMessagesSilently();
  }

  private handleExecutionFailed(event: ServerEvent): void {
    this.isGenerating = false;
    this.completionVisible = false;
    this.generationInterrupted = false;
    this.generationInterruptionReason = '';
    this.retryAttempt = 0;
    this.retryMessage = '';
    const data = event.data;
    const error: SessionStructuredError | undefined =
      data !== undefined && data !== null ? data.error : undefined;
    this.applyGenerationError(error, eventErrorMessage(event));
    this.requestScroll();
    this.refreshMessagesSilently();
  }

  private handleExecutionInterrupted(event: ServerEvent): void {
    this.isGenerating = false;
    this.completionVisible = false;
    this.generationFailed = false;
    this.generationMessage = '';
    this.generationInterrupted = true;
    const data = event.data;
    const reason: string = data !== undefined && data !== null && typeof data.reason === 'string' ? data.reason : '';
    this.generationInterruptionReason = reason;
    this.requestScroll();
    this.refreshMessagesSilently();
  }

  private applyGenerationError(error: SessionStructuredError | undefined, fallbackMessage: string): void {
    this.generationFailed = true;
    if (error !== undefined && error !== null) {
      this.generationMessage = typeof error.message === 'string' ? error.message : fallbackMessage;
      this.generationErrorType = typeof error.type === 'string' ? error.type : '';
      this.generationErrorStatus = typeof error.status === 'number' ? error.status : 0;
      this.generationErrorRetryAfterMs = typeof error.retryAfterMs === 'number' ? error.retryAfterMs : -1;
      const response = error.response;
      this.generationErrorBody = response !== undefined && response !== null && typeof response.body === 'string'
        ? response.body
        : '';
    } else {
      this.generationMessage = fallbackMessage;
      this.generationErrorType = '';
      this.generationErrorStatus = 0;
      this.generationErrorRetryAfterMs = -1;
      this.generationErrorBody = '';
    }
  }

  private upsertStreamingTool(id: string, name: string, status: string, detail: string): void {
    const next: ToolCardView[] = [];
    let found: boolean = false;
    for (let index = 0; index < this.streamingTools.length; index++) {
      const tool: ToolCardView = this.streamingTools[index];
      if (tool.id === id) {
        const nextName: string = name.length > 0 ? name : tool.name;
        const nextStatus: string = status.length > 0 ? status : tool.status;
        const nextDetail: string = detail.length > 0 ? detail : tool.detail;
        next.push({ id: tool.id, name: nextName, status: nextStatus, detail: nextDetail });
        found = true;
      } else {
        next.push(tool);
      }
    }
    if (!found) {
      next.push({ id: id, name: name, status: status, detail: detail });
    }
    this.streamingTools = next;
  }

  private markRunningToolsStopped(): void {
    if (this.streamingTools.length === 0) {
      return;
    }
    const next: ToolCardView[] = [];
    for (let index = 0; index < this.streamingTools.length; index++) {
      const tool: ToolCardView = this.streamingTools[index];
      if (tool.status === 'running' || tool.status === 'streaming') {
        next.push({ id: tool.id, name: tool.name, status: 'error', detail: tool.detail });
      } else {
        next.push(tool);
      }
    }
    this.streamingTools = next;
  }

  private summarizeToolInput(input: Record<string, Object> | undefined): string {
    if (input === undefined || input === null) {
      return '';
    }
    try {
      const serialized: string = JSON.stringify(input);
      return truncateText(serialized, 120);
    } catch (error) {
      return '';
    }
  }

  private summarizeToolContent(content: ToolContentPart[] | undefined): string {
    if (content === undefined || content === null) {
      return '';
    }
    for (let index = 0; index < content.length; index++) {
      const part: ToolContentPart = content[index];
      if (typeof part.text === 'string' && part.text.trim().length > 0) {
        const singleLine: string = part.text.trim().split('\n').join(' ');
        return truncateText(singleLine, 100);
      }
    }
    return '';
  }

  private handleTextStarted(event: ServerEvent): void {
    const messageID: string = this.assistantMessageIDOf(event);
    if (messageID.length > 0) {
      if (this.streamingMessageID !== messageID) {
        this.streamingMessageID = messageID;
        this.streamingText = '';
      } else if (this.ordinalOf(event) === 0) {
        this.streamingText = '';
      }
    }
    this.isGenerating = true;
    this.requestScroll();
  }

  private handleTextDelta(event: ServerEvent): void {
    const messageID: string = this.assistantMessageIDOf(event);
    if (messageID.length > 0 && this.streamingMessageID !== messageID) {
      this.streamingMessageID = messageID;
      this.streamingText = '';
    }
    const data = event.data;
    const delta: string = data !== undefined && data !== null && typeof data.delta === 'string' ? data.delta : '';
    if (delta.length > 0) {
      this.streamingText += delta;
    }
    this.isGenerating = true;
    this.requestScroll();
  }

  private handleTextEnded(event: ServerEvent): void {
    const messageID: string = this.assistantMessageIDOf(event);
    const data = event.data;
    const fullText: string = data !== undefined && data !== null && typeof data.text === 'string' ? data.text : '';
    if (messageID.length > 0 && messageID === this.streamingMessageID &&
      this.ordinalOf(event) === 0 && fullText.length > 0) {
      this.streamingText = fullText;
    }
    this.requestScroll();
  }

  private assistantMessageIDOf(event: ServerEvent): string {
    const data = event.data;
    if (data === undefined || data === null) {
      return '';
    }
    return typeof data.assistantMessageID === 'string' ? data.assistantMessageID : '';
  }

  private ordinalOf(event: ServerEvent): number {
    const data = event.data;
    if (data === undefined || data === null) {
      return -1;
    }
    return typeof data.ordinal === 'number' ? data.ordinal : -1;
  }

  private clearGenerationNotice(): void {
    this.generationFailed = false;
    this.generationMessage = '';
    this.generationErrorType = '';
    this.generationErrorStatus = 0;
    this.generationErrorRetryAfterMs = -1;
    this.generationErrorBody = '';
    this.generationInterrupted = false;
    this.generationInterruptionReason = '';
    this.retryAttempt = 0;
    this.retryMessage = '';
    this.completionVisible = false;
    this.completionFinish = '';
    this.completionInputTokens = -1;
    this.completionOutputTokens = -1;
  }

  private handleReconnecting(attempt: number, delayMs: number, kind: OpenCodeErrorKind, statusCode: number): void {
    if (this.isDisposed) {
      return;
    }
    this.streamState = StreamState.Reconnecting;
    this.reconnectAttempt = attempt;
    this.reconnectDelayMs = delayMs;
    this.streamHasError = false;
    if (this.isGenerating) {
      this.isGenerating = false;
      this.markRunningToolsStopped();
      this.requestScroll();
    }
  }

  private handleStreamError(error: OpenCodeError): void {
    if (this.isDisposed) {
      return;
    }
    this.streamConnection = undefined;
    this.streamState = StreamState.Disconnected;
    this.streamHasError = true;
    this.streamErrorKind = error.kind;
    this.streamErrorStatusCode = error.statusCode;
    this.streamErrorDetail = serverDetailOf(error);
    this.reconnectAttempt = 0;
    this.reconnectDelayMs = 0;
    if (this.isGenerating) {
      this.isGenerating = false;
      this.markRunningToolsStopped();
      this.requestScroll();
    }
  }

  private async refreshMessagesSilently(): Promise<void> {
    const service: ChatService | undefined = this.chatService;
    if (service === undefined) {
      return;
    }
    try {
      const loaded: Message[] = await service.listMessages(this.sessionID);
      if (this.isDisposed) {
        return;
      }
      this.applyLoadedMessages(loaded);
      if (!this.isGenerating) {
        this.hasPendingUser = false;
        this.pendingUserText = '';
        this.streamingMessageID = '';
        this.streamingText = '';
        this.streamingTools = [];
      }
      this.requestScroll();
    } catch (error) {
      if (this.isDisposed) {
        return;
      }
      this.setSendError(error);
    }
  }

  private applyLoadedMessages(loaded: Message[]): void {
    const display: Message[] = [];
    for (let index = 0; index < loaded.length; index++) {
      const message: Message = loaded[index];
      if (message.type === 'user') {
        if (message.text.length > 0) {
          display.push(message);
        }
      } else if (message.type === 'assistant') {
        if (assistantMessageText(message).length > 0 || assistantToolParts(message).length > 0) {
          display.push(message);
        }
      }
    }
    this.messages = display;
  }

  private setLoadError(error: Object): void {
    this.loadError = true;
    if (error instanceof OpenCodeError) {
      this.loadErrorKind = error.kind;
      this.loadErrorStatusCode = error.statusCode;
    } else {
      this.loadErrorKind = OpenCodeErrorKind.Unknown;
      this.loadErrorStatusCode = 0;
    }
    this.loadErrorDetail = serverDetailOf(error);
  }

  private setSendError(error: Object): void {
    this.sendError = true;
    if (error instanceof OpenCodeError) {
      this.sendErrorKind = error.kind;
      this.sendErrorStatusCode = error.statusCode;
    } else {
      this.sendErrorKind = OpenCodeErrorKind.Unknown;
      this.sendErrorStatusCode = 0;
    }
    this.sendErrorDetail = serverDetailOf(error);
  }

  private canSend(): boolean {
    return !this.isSending && !this.isGenerating &&
      this.streamState === StreamState.Connected &&
      this.inputText.trim().length > 0;
  }

  private async sendPrompt(): Promise<void> {
    if (!this.canSend()) {
      return;
    }
    const service: ChatService | undefined = this.chatService;
    if (service === undefined) {
      return;
    }
    const text: string = this.inputText.trim();
    this.inputText = '';
    this.sendError = false;
    this.sendErrorDetail = '';
    this.clearGenerationNotice();
    this.hasPendingUser = true;
    this.pendingUserText = text;
    this.streamingMessageID = '';
    this.streamingText = '';
    this.streamingTools = [];
    this.isGenerating = true;
    this.isSending = true;
    this.requestScroll();
    try {
      await service.sendPrompt(this.sessionID, text);
      if (this.isDisposed) {
        return;
      }
      this.isSending = false;
    } catch (error) {
      if (this.isDisposed) {
        return;
      }
      this.isSending = false;
      this.isGenerating = false;
      this.hasPendingUser = false;
      this.pendingUserText = '';
      this.inputText = text;
      this.setSendError(error);
      this.requestScroll();
    }
  }

  private requestScroll(): void {
    if (this.isDisposed) {
      return;
    }
    if (this.scrollTimer !== -1) {
      clearTimeout(this.scrollTimer);
    }
    this.scrollTimer = setTimeout(() => {
      this.scrollTimer = -1;
      if (this.isDisposed) {
        return;
      }
      try {
        this.scroller.scrollEdge(Edge.Bottom);
      } catch (error) {
        // The list is not attached yet (loading/error state).
      }
    }, 50);
  }

  private sessionHeading(): ResourceStr {
    if (this.sessionTitle.trim().length === 0) {
      return $r('app.string.session_untitled');
    }
    return this.sessionTitle.trim();
  }

  private isUserMessage(message: Message): boolean {
    return message.type === 'user';
  }

  private messageBody(message: Message): string {
    if (message.type === 'user') {
      return message.text;
    }
    if (message.type === 'assistant') {
      return assistantMessageText(message);
    }
    return '';
  }

  private assistantTextOf(message: Message): string {
    if (message.type === 'assistant') {
      return assistantMessageText(message);
    }
    return '';
  }

  private isRichAssistant(message: Message): boolean {
    if (message.type !== 'assistant') {
      return false;
    }
    if (assistantToolParts(message).length > 0) {
      return true;
    }
    return looksLikeMarkdown(assistantMessageText(message));
  }

  private assistantToolsOf(message: Message): ToolCardView[] {
    const cards: ToolCardView[] = [];
    if (message.type !== 'assistant') {
      return cards;
    }
    const parts: MessageToolPart[] = assistantToolParts(message);
    for (let index = 0; index < parts.length; index++) {
      cards.push(this.toolViewFromPart(parts[index]));
    }
    return cards;
  }

  private toolViewFromPart(part: MessageToolPart): ToolCardView {
    const state = part.state;
    let status: string = 'completed';
    let detail: string = '';
    if (state.status === 'error') {
      status = 'error';
      detail = typeof state.error.message === 'string' ? state.error.message : '';
    } else if (state.status === 'streaming') {
      status = 'running';
      detail = typeof state.input === 'string' ? state.input : '';
    } else if (state.status === 'running') {
      status = 'running';
      detail = this.summarizeToolInput(state.input);
    } else {
      status = 'completed';
      detail = this.summarizeToolContent(state.content);
      if (detail.length === 0) {
        detail = this.summarizeToolInput(state.input);
      }
    }
    return { id: part.id, name: part.name, status: status, detail: detail };
  }

  private toolKey(tool: ToolCardView): string {
    return tool.id + '#' + tool.status + '#' + tool.detail;
  }

  private toolNameText(tool: ToolCardView): ResourceStr {
    if (tool.name.trim().length === 0) {
      return $r('app.string.chat_tool_generic');
    }
    return tool.name.trim();
  }

  private toolStatusText(status: string): Resource {
    if (status === 'completed') {
      return $r('app.string.chat_tool_completed');
    }
    if (status === 'error') {
      return $r('app.string.chat_tool_error');
    }
    if (status === 'streaming') {
      return $r('app.string.chat_tool_streaming');
    }
    return $r('app.string.chat_tool_running');
  }

  private toolStatusColor(status: string): Resource {
    if (status === 'completed') {
      return $r('app.color.success_text');
    }
    if (status === 'error') {
      return $r('app.color.error_text');
    }
    return $r('app.color.text_secondary');
  }

  private sendErrorText(): Resource {
    return errorMessageFor(this.sendErrorKind, this.sendErrorStatusCode);
  }

  private generationFailedText(): Resource {
    if (this.generationMessage.length > 0) {
      return $r('app.string.chat_generation_failed_with_message', this.generationMessage);
    }
    return $r('app.string.chat_generation_failed');
  }

  private reconnectDelaySeconds(): number {
    return Math.max(1, Math.round(this.reconnectDelayMs / 1000));
  }

  private interruptionText(): Resource {
    if (this.generationInterruptionReason === 'user') {
      return $r('app.string.chat_interrupted_user');
    }
    if (this.generationInterruptionReason === 'shutdown') {
      return $r('app.string.chat_interrupted_shutdown');
    }
    if (this.generationInterruptionReason === 'superseded') {
      return $r('app.string.chat_interrupted_superseded');
    }
    if (this.generationInterruptionReason === 'inactivity') {
      return $r('app.string.chat_interrupted_inactivity');
    }
    return $r('app.string.chat_interrupted_generic');
  }

  @Builder
  toolCard(tool: ToolCardView) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.toolNameText(tool))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (tool.detail.length > 0) {
          Text(tool.detail)
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        } else if (tool.status === 'error') {
          Text($r('app.string.chat_tool_failed_default'))
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.toolStatusText(tool.status))
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.toolStatusColor(tool.status))
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(10)
    .backgroundColor($r('app.color.surface_muted'))
  }

  @Builder
  bubble(params: BubbleParams) {
    Row() {
      Column({ space: 6 }) {
        if (params.isStreaming && params.text.length === 0) {
          Row({ space: 6 }) {
            LoadingProgress()
              .width(14)
              .height(14)
              .color($r('app.color.text_secondary'))
            Text($r('app.string.chat_thinking'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
          }
          .alignItems(VerticalAlign.Center)
        } else {
          Text(params.text)
            .fontSize(16)
            .lineHeight(24)
            .fontColor($r('app.color.text_primary'))
            .copyOption(CopyOptions.LocalDevice)
        }
        if (params.isStreaming && params.text.length > 0) {
          Row({ space: 6 }) {
            LoadingProgress()
              .width(12)
              .height(12)
              .color($r('app.color.text_secondary'))
            Text($r('app.string.chat_generating'))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          .alignItems(VerticalAlign.Center)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .padding(12)
      .borderRadius(16)
      .constraintSize({ maxWidth: '84%' })
      .backgroundColor(params.isUser ? $r('app.color.selected_background') : $r('app.color.input_background'))
      .border({
        width: params.isUser ? 0 : 1,
        color: $r('app.color.border_default')
      })
    }
    .width('100%')
    .justifyContent(params.isUser ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  richAssistantBubble(message: Message) {
    Row() {
      Column({ space: 8 }) {
        if (this.assistantTextOf(message).length > 0) {
          MarkdownView({
            markdown: this.assistantTextOf(message),
            onHeightChanged: (): void => {
              this.requestScroll();
            }
          })
        }
        ForEach(this.assistantToolsOf(message), (tool: ToolCardView): void => {
          this.toolCard(tool)
        }, (tool: ToolCardView): string => this.toolKey(tool))
      }
      .width('88%')
      .alignItems(HorizontalAlign.Start)
      .padding(12)
      .borderRadius(16)
      .backgroundColor($r('app.color.input_background'))
      .border({ width: 1, color: $r('app.color.border_default') })
    }
    .width('100%')
    .justifyContent(FlexAlign.Start)
  }

  build() {
    NavDestination() {
      Column({ space: 0 }) {
        Column({ space: 6 }) {
          Text(this.sessionHeading())
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: 8 }) {
            if (this.streamState === StreamState.Connecting) {
              LoadingProgress()
                .width(12)
                .height(12)
                .color($r('app.color.text_secondary'))
              Text($r('app.string.chat_stream_connecting'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            } else if (this.streamState === StreamState.Reconnecting) {
              LoadingProgress()
                .width(12)
                .height(12)
                .color($r('app.color.text_secondary'))
              Text($r('app.string.chat_stream_reconnecting',
                this.reconnectAttempt.toString(), this.reconnectDelaySeconds().toString()))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .layoutWeight(1)
            } else if (this.streamState === StreamState.Connected) {
              Row()
                .width(6)
                .height(6)
                .borderRadius(3)
                .backgroundColor($r('app.color.success_text'))
              Text($r('app.string.chat_stream_connected'))
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            } else {
              Row()
                .width(6)
                .height(6)
                .borderRadius(3)
                .backgroundColor($r('app.color.error_text'))
              Text(this.streamHasError
                ? errorMessageFor(this.streamErrorKind, this.streamErrorStatusCode)
                : $r('app.string.chat_stream_disconnected'))
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.error_text'))
                .layoutWeight(1)
              Button($r('app.string.chat_reconnect_button'))
                .type(ButtonType.Normal)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.accent'))
                .backgroundColor($r('app.color.selected_background'))
                .height(30)
                .borderRadius(8)
                .padding({ left: 10, right: 10 })
                .onClick(() => {
                  this.reconnectStream();
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          if (this.streamState === StreamState.Disconnected && this.streamHasError &&
            this.streamErrorDetail.length > 0) {
            Text($r('app.string.error_server_detail', this.streamErrorDetail))
              .fontSize(11)
              .lineHeight(16)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 16, right: 16, top: 14, bottom: 10 })

        if (this.isLoading) {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(28)
              .height(28)
              .color($r('app.color.accent'))
            Text($r('app.string.loading_messages'))
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.loadError) {
          Column({ space: 16 }) {
            Column({ space: 8 }) {
              Text(errorMessageFor(this.loadErrorKind, this.loadErrorStatusCode))
                .fontSize(15)
                .lineHeight(22)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.error_text'))
                .width('100%')
              if (this.loadErrorDetail.length > 0) {
                Text($r('app.string.error_server_detail', this.loadErrorDetail))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor($r('app.color.text_secondary'))
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(16)
            .backgroundColor($r('app.color.error_background'))

            Button($r('app.string.action_retry'))
              .type(ButtonType.Normal)
              .width('100%')
              .height(46)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.on_accent_text'))
              .backgroundColor($r('app.color.accent'))
              .borderRadius(12)
              .onClick(() => {
                this.isLoading = true;
                this.hasStarted = true;
                this.connectAndLoad();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 20, right: 20 })
        } else if (this.messages.length === 0 && !this.hasPendingUser && !this.isGenerating) {
          Column({ space: 8 }) {
            Text($r('app.string.chat_empty_title'))
              .fontSize(20)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.chat_empty_messages'))
              .fontSize(14)
              .lineHeight(22)
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 24, right: 24 })
        } else {
          List({ space: 12, scroller: this.scroller }) {
            ForEach(this.messages, (message: Message): void => {
              ListItem() {
                if (this.isUserMessage(message)) {
                  this.bubble({
                    isUser: true,
                    text: this.messageBody(message),
                    isStreaming: false
                  })
                } else if (this.isRichAssistant(message)) {
                  this.richAssistantBubble(message)
                } else {
                  this.bubble({
                    isUser: false,
                    text: this.messageBody(message),
                    isStreaming: false
                  })
                }
              }
            }, (message: Message): string => message.id)
            if (this.hasPendingUser) {
              ListItem() {
                this.bubble({
                  isUser: true,
                  text: this.pendingUserText,
                  isStreaming: false
                })
              }
            }
            if ((this.streamingMessageID.length > 0 || this.isGenerating) &&
              !(this.streamingText.length === 0 && this.streamingTools.length > 0)) {
              ListItem() {
                this.bubble({
                  isUser: false,
                  text: this.streamingText,
                  isStreaming: this.isGenerating
                })
              }
            }
            if (this.streamingTools.length > 0) {
              ListItem() {
                Row() {
                  Column({ space: 6 }) {
                    ForEach(this.streamingTools, (tool: ToolCardView): void => {
                      this.toolCard(tool)
                    }, (tool: ToolCardView): string => this.toolKey(tool))
                  }
                  .width('88%')
                }
                .width('100%')
                .justifyContent(FlexAlign.Start)
              }
            }
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16 })
          .scrollBar(BarState.Off)
        }

        if (this.retryAttempt > 0 || this.generationFailed || this.generationInterrupted ||
          this.completionVisible || this.sendError) {
          Column({ space: 8 }) {
            if (this.retryAttempt > 0) {
              Column({ space: 4 }) {
                Text($r('app.string.chat_retry_notice', this.retryAttempt.toString()))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.warning_text'))
                  .width('100%')
                if (this.retryMessage.length > 0) {
                  Text(this.retryMessage)
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_secondary'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor($r('app.color.warning_background'))
            }
            if (this.generationFailed) {
              Column({ space: 4 }) {
                Text(this.generationFailedText())
                  .fontSize(13)
                  .lineHeight(19)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.error_text'))
                  .width('100%')
                if (this.generationErrorType.length > 0) {
                  Text(this.generationErrorStatus > 0
                    ? $r('app.string.chat_error_type_status', this.generationErrorType, this.generationErrorStatus.toString())
                    : $r('app.string.chat_error_type', this.generationErrorType))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_secondary'))
                    .width('100%')
                }
                if (this.generationErrorRetryAfterMs > 0) {
                  Text($r('app.string.chat_error_retry_after',
                    Math.ceil(this.generationErrorRetryAfterMs / 1000).toString()))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_secondary'))
                    .width('100%')
                }
                if (this.generationErrorBody.length > 0) {
                  Text($r('app.string.chat_error_body', truncateText(this.generationErrorBody, 200)))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_secondary'))
                    .maxLines(3)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor($r('app.color.error_background'))
            }
            if (this.generationInterrupted) {
              Column() {
                Text(this.interruptionText())
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor($r('app.color.text_secondary'))
                  .width('100%')
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor($r('app.color.surface_muted'))
            }
            if (this.completionVisible) {
              Column({ space: 4 }) {
                Text($r('app.string.chat_completion_succeeded'))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.success_text'))
                  .width('100%')
                if (this.completionFinish === 'length') {
                  Text($r('app.string.chat_finish_length'))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.error_text'))
                    .width('100%')
                }
                if (this.completionFinish === 'content-filter') {
                  Text($r('app.string.chat_finish_content_filter'))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.error_text'))
                    .width('100%')
                }
                if (this.completionInputTokens >= 0 && this.completionOutputTokens >= 0) {
                  Text($r('app.string.chat_completion_tokens',
                    this.completionInputTokens.toString(), this.completionOutputTokens.toString()))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_secondary'))
                    .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor($r('app.color.success_background'))
            }
            if (this.sendError) {
              Column({ space: 4 }) {
                Text(this.sendErrorText())
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor($r('app.color.error_text'))
                  .width('100%')
                if (this.sendErrorDetail.length > 0) {
                  Text($r('app.string.error_server_detail', this.sendErrorDetail))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_secondary'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor($r('app.color.error_background'))
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })
        }

        Row({ space: 8 }) {
          TextInput({ placeholder: $r('app.string.chat_input_placeholder'), text: this.inputText })
            .layoutWeight(1)
            .height(44)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .backgroundColor($r('app.color.surface_muted'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_default') })
            .enabled(!this.isSending)
            .onChange((value: string) => {
              this.inputText = value;
              this.sendError = false;
              this.sendErrorDetail = '';
            })
          Button($r('app.string.chat_send_button'))
            .type(ButtonType.Normal)
            .height(44)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent_text'))
            .backgroundColor($r('app.color.accent'))
            .borderRadius(12)
            .padding({ left: 16, right: 16 })
            .enabled(this.canSend())
            .onClick(() => {
              this.sendPrompt();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 12 })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.page_background'))
    }
    .title($r('app.string.chat_title'))
    .onReady((ctx: NavDestinationContext) => {
      this.setupFromContext(ctx);
    })
    .onShown((_reason: VisibilityChangeReason) => {
      this.handleShown();
    })
  }
}
