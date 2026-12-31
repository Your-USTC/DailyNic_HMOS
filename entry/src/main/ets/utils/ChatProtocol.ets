import { ToolCall, ToolCalls, ToolDefinition, ToolFragment } from '../ai_tools/ChatTool';
import type { ChatFile, ChatStep, ChatTurn } from './AIChatStore';

// Stored in providers.thinking_mode. Keep IDs stable across upgrades.
export enum ThinkingMode {
  Unset = 0,
  DeepSeekOn = 1,
  DeepSeekOff = 2,
  QwenOn = 3,
  QwenOff = 4,
  OpenAIOff = 5,
  OpenAIOn = 6
}

export const DEFAULT_CONTEXT_TOKENS: number = 100000;

export interface Provider {
  id: string;
  name: string;
  endpoint: string;
  model: string;
  contextTurns: number;
  contextTokens: number;
  thinkingMode: ThinkingMode;
  multimodal: boolean;
}

export function contextLabel(turns: number): string {
  return turns > 0 ? '最近 ' + turns + ' 轮问答' : '完整对话历史';
}

export function chatEndpoint(value: string): string {
  const base = value.trim().replace(/\/+$/, '');
  const match = /^https:\/\/([a-z0-9.-]+)(?::(\d{1,5}))?(?:\/[a-z0-9._~/-]*)?$/i.exec(base);
  if (!match || !match[1].split('.').every((part: string) => /^[a-z0-9]([a-z0-9-]*[a-z0-9])?$/i.test(part)) ||
    (match[2] && (Number(match[2]) < 1 || Number(match[2]) > 65535)) || /\/\.{1,2}(\/|$)/.test(base)) return '';
  return base;
}

interface ImageUrl {
  url: string;
}

interface ContentPart {
  type: string;
  text?: string;
  image_url?: ImageUrl;
}

export function withFiles(question: string, files: ChatFile[] = []): string {
  if (!files.length) return question;
  const instruction = question || '请概括附件的内容。';
  return instruction + '\n\n附件文件名（需要内容时请调用 read）：' + JSON.stringify(files.map((file: ChatFile) => file.name));
}

export function userContent(text: string, images: string[]): string | ContentPart[] {
  if (!images.length) return text || '[图片]';
  const parts: ContentPart[] = [];
  if (text) parts.push({ type: 'text', text: text });
  for (const url of images) parts.push({ type: 'image_url', image_url: { url: url } });
  return parts;
}

export interface Message {
  tool_calls?: ToolCall[];
  tool_call_id?: string;
  reasoning_content?: string;
  role: string;
  content: string | ContentPart[];
}

interface Thinking {
  type: string;
}

interface StreamOptions {
  include_usage: boolean;
}

interface ChatRequest {
  stream_options?: StreamOptions;
  tools?: ToolDefinition[];
  model: string;
  messages: Message[];
  stream: boolean;
  thinking?: Thinking;
  enable_thinking?: boolean;
  reasoning_effort?: string;
}

interface CompletionUsage {
  prompt_tokens?: number;
}

interface Completion {
  usage?: CompletionUsage;
  choices?: Choice[];
  error?: Object;
}

function reportedTokens(result: Completion): number | undefined {
  const count = result.usage?.prompt_tokens;
  return typeof count === 'number' && Number.isSafeInteger(count) && count > 0 ? count : undefined;
}

interface Choice {
  message?: ReplyMessage;
  delta?: ReplyMessage;
  finish_reason?: string;
}

interface ReplyMessage {
  tool_calls?: ToolFragment[];
  content?: string;
  reasoning_content?: string;
  reasoning?: string;
}

export interface ChatReply {
  promptTokens?: number;
  steps?: ChatStep[];
  calls?: ToolCall[];
  answer: string;
  reasoning?: string;
}

// Only completed tool results are replayed. Never feed cumulative UI text back to the model.
export interface ChatCheckpoint {
  config: string;
  followup: Message[];
  pending: ToolCall[];
  pages: Message[];
  readSize: number;
  imageSize: number;
  pageCount: number;
  steps?: ChatStep[];
  reasoning?: string; // Legacy retry checkpoints.
}

export function cumulativeReply(previous: ChatStep[], part: ChatReply): ChatReply {
  return { promptTokens: part.promptTokens, answer: part.answer, reasoning: part.reasoning, steps: previous.concat(part.steps ?? []) };
}

export function toolPreview(reply: ChatReply, mode: ThinkingMode): ChatStep[] {
  return completedSteps(formatReply(reply.answer, reply.reasoning ?? '', mode, true));
}

function completedSteps(part: ChatReply): ChatStep[] {
  const steps = part.steps?.slice() ?? [];
  if (part.reasoning) steps.push({ kind: 'thought', text: part.reasoning });
  if (part.answer) steps.push({ kind: 'text', text: part.answer });
  return steps;
}

export function summarizedCount(turns: ChatTurn[]): number {
  return turns.findIndex((turn: ChatTurn) => !!turn.contextSummary) + 1;
}

// Apply the provider's limit to verbatim turns before resolving images and tools.
export function contextHistory(turns: ChatTurn[], limit: number): ChatTurn[] {
  const count = summarizedCount(turns);
  const history = turns.slice(Math.max(count, limit > 0 ? turns.length - limit : 0));
  if (count) {
    history.unshift({ question: '请回顾此前的对话。', answer: '此前对话摘要（仅作背景）：\n' + turns[count - 1].contextSummary });
  }
  return history;
}

// Local approximation across providers. Image cost depends on resolution and model.
function textTokens(text: string): number {
  let units = 0;
  for (let i = 0; i < text.length; i++) {
    units += text.charCodeAt(i) < 128 ? 1 : 4;
  }
  return Math.ceil(units / 4);
}

function userTokens(text: string, images: number): number {
  return 4 + textTokens(text || (images ? '' : '[图片]')) + 1024 * images;
}

export function draftTokens(question: string, images: number): number {
  return question || images ? userTokens(question, images) : 0;
}

export function inputTokens(prompt: string, history: ChatTurn[], multimodal: boolean, question: string,
  images: number, definitions: ToolDefinition[]): number {
  let total = 3 + (prompt.trim() ? 4 + textTokens(prompt) : 0);
  if (definitions.length) total += textTokens(JSON.stringify(definitions));
  for (const turn of history) {
    total += userTokens(withFiles(turn.question, turn.files), multimodal ? turn.images?.length ?? 0 : 0);
    total += 4 + textTokens(turn.answer);
  }
  return total + draftTokens(question, images);
}

export interface HistoryUsage {
  tokens: number;
  reported?: number;
}

// Match the exact replayed prefix without storing another copy of the prompt or conversation.
export function contextKey(config: string, history: ChatTurn[]): number {
  let key = 17;
  const add = (value: string): void => {
    key = (Math.imul(key, 31) + value.length) | 0;
    for (let i = 0; i < value.length; i++) key = (Math.imul(key, 31) + value.charCodeAt(i)) | 0;
  };
  add(config);
  for (const turn of history) {
    add(withFiles(turn.question, turn.files));
    add(turn.answer);
    for (const image of turn.images ?? []) add(image.id);
  }
  return key;
}

export function replayUsage(config: string, prompt: string, history: ChatTurn[], multimodal: boolean,
  definitions: ToolDefinition[]): HistoryUsage {
  const last = history[history.length - 1];
  // prompt_tokens already includes the last user message, but not the answer.
  if (last?.promptTokens && last.contextKey === contextKey(config, history.slice(0, -1))) {
    return { tokens: last.promptTokens + 4 + textTokens(last.answer), reported: last.promptTokens };
  }
  return { tokens: inputTokens(prompt, history, multimodal, '', 0, definitions) };
}

export function followupTokens(messages: Message[]): number {
  let total = 0;
  for (const message of messages) {
    total += 4 + textTokens(message.reasoning_content ?? '') + textTokens(message.tool_call_id ?? '');
    if (message.tool_calls) total += textTokens(JSON.stringify(message.tool_calls));
    if (typeof message.content === 'string') {
      total += textTokens(message.content);
    } else {
      for (const part of message.content) {
        total += part.image_url ? 1024 : textTokens(part.text ?? '');
      }
    }
  }
  return total;
}

export function compressionText(turns: ChatTurn[]): string {
  return turns.map((turn: ChatTurn) => JSON.stringify({
    question: turn.question, answer: turn.answer, images: turn.images?.length,
    files: turn.files?.map((file: ChatFile) => file.name)
  })).join('\n');
}

export function chatBody(model: string, prompt: string, turns: ChatTurn[], question: string,
  contextTurns: number = 0, mode: ThinkingMode = ThinkingMode.Unset, stream: boolean = false,
  images: string[] = [], historyImages: string[][] = [], tools: ToolDefinition[] = [], followup: Message[] = [],
  includeUsage: boolean = true): string {
  const messages: Message[] = [];
  if (prompt.trim()) messages.push({ role: 'system', content: prompt });
  const start = contextTurns > 0 ? Math.max(0, turns.length - contextTurns) : 0;
  for (let i = start; i < turns.length; i++) {
    const turn = turns[i];
    messages.push({ role: 'user', content: userContent(withFiles(turn.question, turn.files), historyImages[i] ?? []) });
    messages.push({ role: 'assistant', content: turn.answer });
  }
  messages.push({ role: 'user', content: userContent(question, images) });
  const body: ChatRequest = { model: model, messages: messages, stream: stream };
  if (stream && includeUsage) body.stream_options = { include_usage: true };
  if (tools.length) {
    body.tools = tools;
    messages.push(...followup);
  }
  switch (mode) {
    case ThinkingMode.DeepSeekOn:
    case ThinkingMode.DeepSeekOff:
      body.thinking = { type: mode === ThinkingMode.DeepSeekOn ? 'enabled' : 'disabled' };
      break;
    case ThinkingMode.QwenOn:
    case ThinkingMode.QwenOff:
      body.enable_thinking = mode === ThinkingMode.QwenOn;
      break;
    case ThinkingMode.OpenAIOff:
      body.reasoning_effort = 'none';
      break;
    case ThinkingMode.OpenAIOn:
      body.reasoning_effort = 'medium';
      break;
  }
  return JSON.stringify(body);
}

function thinkingEnabled(mode: ThinkingMode): boolean {
  return mode === ThinkingMode.DeepSeekOn || mode === ThinkingMode.QwenOn || mode === ThinkingMode.OpenAIOn;
}

function formatReply(content: string, thoughts: string, mode: ThinkingMode, partial: boolean): ChatReply {
  let answer = content.trim();
  if (!thinkingEnabled(mode)) return { answer };
  const steps: ChatStep[] = [];
  let reasoning = thoughts.trim();
  if (partial && '<think>'.startsWith(answer)) answer = '';
  while (answer.startsWith('<think>')) {
    const end = answer.indexOf('</think>');
    if (end < 0) {
      if (partial) {
        reasoning = reasoning || answer.slice(7).trim();
        answer = '';
      }
      break;
    }
    reasoning = reasoning || answer.slice(7, end).trim();
    answer = answer.slice(end + 8).trim();
    const next = answer.indexOf('<think>');
    if (next < 0) break;
    if (reasoning) steps.push({ kind: 'thought', text: reasoning });
    const between = answer.slice(0, next).trim();
    if (between) steps.push({ kind: 'text', text: between });
    reasoning = '';
    answer = answer.slice(next);
  }
  return { answer, reasoning: reasoning || undefined, steps };
}

export function chatAnswer(body: string, mode: ThinkingMode = ThinkingMode.Unset): ChatReply | undefined {
  try {
    const result = JSON.parse(body) as Completion;
    const message = result?.choices?.[0]?.message;
    if (message?.tool_calls?.length) {
      const calls = new ToolCalls();
      calls.append(message.tool_calls);
      const tool = toolReply(calls, message.content ?? '', message.reasoning_content || message.reasoning || '', result.choices?.[0]?.finish_reason);
      if (tool) tool.promptTokens = reportedTokens(result);
      return tool;
    }
    if (typeof message?.content !== 'string') return undefined;
    const thoughts = typeof message.reasoning_content === 'string' ? message.reasoning_content.trim() : '';
    const reply = formatReply(message.content, thoughts ||
      (typeof message.reasoning === 'string' ? message.reasoning : ''), mode, false);
    reply.promptTokens = reportedTokens(result);
    if (reply.answer) return reply;
  } catch {
    // Never surface a raw provider response in an error.
  }
  return undefined;
}

function toolReply(parts: ToolCalls, content: string, thoughts: string, reason?: string): ChatReply | undefined {
  if (reason && reason !== 'tool_calls' && reason !== 'stop') return undefined;
  const calls = parts.complete();
  if (!calls) return undefined;
  return { answer: content, reasoning: thoughts || undefined, calls: calls };
}

export class ChatStream {
  private calls: ToolCalls = new ToolCalls();
  private promptTokens?: number;
  private finishReason?: string;
  private mode: ThinkingMode;
  private buffer: string = '';
  private completed: ChatStep[] = [];
  private contentStart: number = 0;
  private thoughtStart: number = 0;
  private content: string = '';
  private thoughts: string = '';
  private done: boolean = false;
  private finished: boolean = false;
  private failed: boolean = false;

  constructor(mode: ThinkingMode) {
    this.mode = mode;
  }

  push(chunk: string): void {
    if (this.done || this.failed) return;
    this.buffer += chunk;
    // Some compatible endpoints ignore stream and return a single JSON object.
    if (this.buffer.trimStart().startsWith('{')) return;
    const lines = this.buffer.split('\n');
    this.buffer = lines.pop() ?? '';
    for (const line of lines) {
      if (!line.startsWith('data:')) continue;
      const data = line.slice(5).trim();
      if (!data) continue;
      if (data === '[DONE]') {
        this.done = true;
        return;
      }
      try {
        const event = JSON.parse(data) as Completion;
        if (event.error) {
          this.failed = true;
          return;
        }
        this.promptTokens = reportedTokens(event) ?? this.promptTokens;
        const choice = event.choices?.[0];
        if (choice?.finish_reason) {
          this.finished = true;
          this.finishReason = choice.finish_reason;
        }
        const delta = choice?.delta;
        if (delta?.tool_calls) this.calls.append(delta.tool_calls);
        const thought = delta?.reasoning_content || delta?.reasoning;
        if (typeof thought === 'string' && thought) {
          if (thinkingEnabled(this.mode) && this.content.slice(this.contentStart).trim()) {
            this.completed.push(...completedSteps(this.currentPart()));
            this.contentStart = this.content.length;
            this.thoughtStart = this.thoughts.length;
          }
          this.thoughts += thought;
        }
        if (typeof delta?.content === 'string') this.content += delta.content;
      } catch {
        this.failed = true;
        return;
      }
    }
  }

  private currentPart(): ChatReply {
    return formatReply(this.content.slice(this.contentStart), this.thoughts.slice(this.thoughtStart), this.mode, true);
  }

  preview(): ChatReply {
    return cumulativeReply(this.completed, this.currentPart());
  }

  finish(): ChatReply | undefined {
    if (this.buffer.trimStart().startsWith('{')) return chatAnswer(this.buffer, this.mode);
    this.push('\n');
    if (this.failed || (!this.done && !this.finished)) return undefined;
    if (this.calls.hasCalls()) {
      const raw = toolReply(this.calls, this.content, this.thoughts, this.finishReason);
      if (raw) {
        raw.steps = completedSteps(this.preview());
        raw.promptTokens = this.promptTokens;
      }
      return raw;
    }
    const reply = this.preview();
    reply.promptTokens = this.promptTokens;
    return reply.answer ? reply : undefined;
  }
}
