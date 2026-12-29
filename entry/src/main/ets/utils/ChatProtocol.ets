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

interface Message {
  role: string;
  content: string;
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
}

interface Choice {
  message?: ReplyMessage;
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
  contextTurns: number = 0, mode: ThinkingMode = ThinkingMode.Unset): string {
  const messages: Message[] = [];
  if (prompt.trim()) messages.push({ role: 'system', content: prompt });
  const start = contextTurns > 0 ? Math.max(0, turns.length - contextTurns) : 0;
  for (let i = start; i < turns.length; i++) {
    const turn = turns[i];
    messages.push({ role: 'user', content: turn.question });
    messages.push({ role: 'assistant', content: turn.answer });
  }
  messages.push({ role: 'user', content: question });
  const body: ChatRequest = { model: model, messages: messages, stream: false };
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

export function chatAnswer(body: string, mode: ThinkingMode = ThinkingMode.Unset): ChatReply | undefined {
  try {
    const result = JSON.parse(body) as Completion;
    const message = result?.choices?.[0]?.message;
    if (typeof message?.content !== 'string') return undefined;
    let answer = message.content.trim();
    let reasoning = '';
    if (mode === ThinkingMode.DeepSeekOn || mode === ThinkingMode.QwenOn || mode === ThinkingMode.OpenAIOn) {
      if (typeof message.reasoning_content === 'string') reasoning = message.reasoning_content.trim();
      if (!reasoning && typeof message.reasoning === 'string') reasoning = message.reasoning.trim();
      // Some compatible endpoints put a leading thinking block in the answer.
      const block = /^<think>([\s\S]*?)<\/think>/.exec(answer);
      if (block) {
        reasoning = reasoning || block[1].trim();
        answer = answer.slice(block[0].length).trim();
      }
    }
    if (answer) return { answer: answer, reasoning: reasoning || undefined };
  } catch {
    // Never surface a raw provider response in an error.
  }
  return undefined;
}
