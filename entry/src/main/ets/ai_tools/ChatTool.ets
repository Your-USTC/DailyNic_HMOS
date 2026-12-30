export interface ToolProperty {
  type: string;
  description: string;
  enum?: string[];
}

export interface ToolParameters {
  type: string;
  properties: Record<string, ToolProperty>;
  required: string[];
  additionalProperties: boolean;
}

export interface ToolFunction {
  name: string;
  description: string;
  parameters: ToolParameters;
}

export interface ToolDefinition {
  type: string;
  function: ToolFunction;
}

export interface ChatTool {
  title: string;
  definition: ToolFunction;
  execute(args: Record<string, Object>, cancelled: () => boolean): Promise<string>;
}

export interface ToolInvocation {
  name: string;
  arguments: string;
}

export interface ToolCall {
  id: string;
  type: string;
  function: ToolInvocation;
}

export interface ToolFragment {
  index?: number;
  id?: string;
  type?: string;
  function?: ToolInvocation;
}

// SSE uses index to interleave calls. Full JSON responses use array order.
export class ToolCalls {
  private calls: ToolCall[] = [];

  append(parts: ToolFragment[]): void {
    if (!Array.isArray(parts)) throw new Error('工具调用格式错误');
    parts.forEach((part: ToolFragment, position: number) => {
      const index = part.index ?? position;
      if (!Number.isInteger(index) || index < 0 || index >= 8 || (part.type && part.type !== 'function')) {
        throw new Error('工具调用无效或过多');
      }
      if (!this.calls[index]) {
        this.calls[index] = { id: '', type: 'function', function: { name: '', arguments: '' } };
      }
      const call = this.calls[index];
      call.id += part.id ?? '';
      call.function.name += part.function?.name ?? '';
      call.function.arguments += part.function?.arguments ?? '';
      if (call.function.arguments.length > 16384 || call.id.length > 256 || call.function.name.length > 64) {
        throw new Error('工具调用过长');
      }
    });
  }

  complete(): ToolCall[] | undefined {
    const ids = new Set<string>();
    for (const call of this.calls) {
      if (!call?.id || !call.function.name || ids.has(call.id)) return undefined;
      ids.add(call.id);
    }
    return this.calls.length ? this.calls : undefined;
  }

  hasCalls(): boolean {
    return this.calls.length > 0;
  }
}

export async function runTool(tools: ChatTool[], call: ToolCall, cancelled: () => boolean): Promise<string> {
  const plugin = tools.find((item: ChatTool) => item.definition.name === call.function.name);
  if (!plugin || cancelled()) return '工具不可用';
  let args: Record<string, Object>;
  try {
    args = JSON.parse(call.function.arguments) as Record<string, Object>;
    if (!args || typeof args !== 'object' || Array.isArray(args)) return '参数必须为对象';
  } catch {
    return '参数不是有效的 JSON';
  }
  let timer = -1;
  try {
    const timeout = new Promise<string>((resolve) => {
      timer = setTimeout(() => resolve('工具执行超时'), 15000);
    });
    const value = await Promise.race([plugin.execute(args, cancelled), timeout]);
    return value.slice(0, 8192);
  } catch {
    return '工具执行失败，请检查参数';
  } finally {
    clearTimeout(timer);
  }
}
