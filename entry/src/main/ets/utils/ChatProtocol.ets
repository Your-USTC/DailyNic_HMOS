import type { ChatTurn } from './AIChatStore';

export interface Provider {
  id: string;
  name: string;
  endpoint: string;
  model: string;
}

export const LOCAL: Provider = { id: '', name: '本地演示', endpoint: '', model: '' };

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

interface Completion {
  choices?: Choice[];
}

interface Choice {
  message?: Message;
}

export function chatBody(model: string, prompt: string, turns: ChatTurn[], question: string): string {
  const messages: Message[] = [];
  if (prompt.trim()) messages.push({ role: 'system', content: prompt });
  for (const turn of turns.slice(-10)) {
    messages.push({ role: 'user', content: turn.question });
    messages.push({ role: 'assistant', content: turn.answer });
  }
  messages.push({ role: 'user', content: question });
  return JSON.stringify({ model: model, messages: messages, stream: false });
}

export function chatAnswer(body: string): string {
  try {
    const result = JSON.parse(body) as Completion;
    const answer = result?.choices?.[0]?.message?.content;
    if (typeof answer === 'string') return answer.trim();
  } catch {
    // Never surface a raw provider response in an error.
  }
  return '';
}
