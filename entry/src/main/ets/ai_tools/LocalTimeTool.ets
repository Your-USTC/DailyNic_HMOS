import { ChatTool, ToolFunction } from './ChatTool';

export class LocalTimeTool implements ChatTool {
  title: string = '本地时间';
  definition: ToolFunction = {
    name: 'local_time',
    description: '读取设备当前日期、时间和时区偏移。',
    parameters: { type: 'object', properties: {}, required: [], additionalProperties: false }
  };

  async execute(args: Record<string, Object>): Promise<string> {
    if (Object.keys(args).length) return '本地时间无需参数';
    return new Date().toString();
  }
}
