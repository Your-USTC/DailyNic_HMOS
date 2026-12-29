import type { ChatTurn } from './AIChatStore';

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

export interface Provider {
  id: string;
  name: string;
  endpoint: string;
  model: string;
  contextTurns: number;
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
  return base.endsWith('/chat/completions') ? base : base + '/chat/completions';
}

interface ImageUrl {
  url: string;
}

interface ContentPart {
  type: string;
  text?: string;
  image_url?: ImageUrl;
}

function userContent(text: string, images: string[]): string | ContentPart[] {
  if (!images.length) return text || '[图片]';
  const parts: ContentPart[] = [];
  if (text) parts.push({ type: 'text', text: text });
  for (const url of images) parts.push({ type: 'image_url', image_url: { url: url } });
  return parts;
}

interface Message {
  role: string;
  content: string | ContentPart[];
}

interface Thinking {
  type: string;
}

interface ChatRequest {
  model: string;
  messages: Message[];
  stream: boolean;
  thinking?: Thinking;
  enable_thinking?: boolean;
  reasoning_effort?: string;
}

interface Completion {
  choices?: Choice[];
  error?: Object;
}

interface Choice {
  message?: ReplyMessage;
  delta?: ReplyMessage;
  finish_reason?: string;
}

interface ReplyMessage {
  content?: string;
  reasoning_content?: string;
  reasoning?: string;
}

export interface ChatReply {
  answer: string;
  reasoning?: string;
}

export function chatBody(model: string, prompt: string, turns: ChatTurn[], question: string,
  contextTurns: number = 0, mode: ThinkingMode = ThinkingMode.Unset, stream: boolean = false,
  images: string[] = [], historyImages: string[][] = []): string {
  const messages: Message[] = [];
  if (prompt.trim()) messages.push({ role: 'system', content: prompt });
  const start = contextTurns > 0 ? Math.max(0, turns.length - contextTurns) : 0;
  for (let i = start; i < turns.length; i++) {
    const turn = turns[i];
    messages.push({ role: 'user', content: userContent(turn.question, historyImages[i] ?? []) });
    messages.push({ role: 'assistant', content: turn.answer });
  }
  messages.push({ role: 'user', content: userContent(question, images) });
  const body: ChatRequest = { model: model, messages: messages, stream: stream };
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

function formatReply(content: string, thoughts: string, mode: ThinkingMode, partial: boolean): ChatReply {
  let answer = content.trim();
  let reasoning = '';
  if (mode === ThinkingMode.DeepSeekOn || mode === ThinkingMode.QwenOn || mode === ThinkingMode.OpenAIOn) {
    reasoning = thoughts.trim();
    if (partial && '<think>'.startsWith(answer)) answer = '';
    if (answer.startsWith('<think>')) {
      const end = answer.indexOf('</think>');
      if (end >= 0) {
        reasoning = reasoning || answer.slice(7, end).trim();
        answer = answer.slice(end + 8).trim();
      } else if (partial) {
        reasoning = reasoning || answer.slice(7).trim();
        answer = '';
      }
    }
  }
  return { answer: answer, reasoning: reasoning || undefined };
}

export function chatAnswer(body: string, mode: ThinkingMode = ThinkingMode.Unset): ChatReply | undefined {
  try {
    const result = JSON.parse(body) as Completion;
    const message = result?.choices?.[0]?.message;
    if (typeof message?.content !== 'string') return undefined;
    const thoughts = typeof message.reasoning_content === 'string' ? message.reasoning_content.trim() : '';
    const reply = formatReply(message.content, thoughts ||
      (typeof message.reasoning === 'string' ? message.reasoning : ''), mode, false);
    if (reply.answer) return reply;
  } catch {
    // Never surface a raw provider response in an error.
  }
  return undefined;
}

export class ChatStream {
  private mode: ThinkingMode;
  private buffer: string = '';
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
        const choice = event.choices?.[0];
        if (choice?.finish_reason) this.finished = true;
        const delta = choice?.delta;
        if (typeof delta?.content === 'string') this.content += delta.content;
        const thought = delta?.reasoning_content || delta?.reasoning;
        if (typeof thought === 'string') this.thoughts += thought;
      } catch {
        this.failed = true;
        return;
      }
    }
  }

  preview(): ChatReply {
    return formatReply(this.content, this.thoughts, this.mode, true);
  }

  finish(): ChatReply | undefined {
    if (this.buffer.trimStart().startsWith('{')) return chatAnswer(this.buffer, this.mode);
    this.push('\n');
    if (this.failed || (!this.done && !this.finished)) return undefined;
    const reply = this.preview();
    return reply.answer ? reply : undefined;
  }
}
