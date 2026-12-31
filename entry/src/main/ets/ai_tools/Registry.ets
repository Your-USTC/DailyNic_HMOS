import UnifiedPreferences, { CHAT_TOOL_LIMIT_KEY } from '../utils/UnifyPreference';
import { ChatTool } from './ChatTool';
import { LocalTimeTool } from './LocalTimeTool';
import { ScheduleTool } from './ScheduleTool';
import { ExamTool } from './ExamTool';
import { TodoTool } from './TodoTool';
import { TodoEditTool } from './TodoEditTool';

export const TOOL_LIMIT_DEFAULT = 3;
export const TOOL_LIMIT_MAX = 999;

export const chatTools: ChatTool[] = [new LocalTimeTool(), new ScheduleTool(), new ExamTool(), new TodoTool(),
  new TodoEditTool()];

export function toolKey(tool: ChatTool): string {
  return 'chat_tool_enabled_' + tool.definition.name;
}

export function enabledTools(): ChatTool[] {
  return chatTools.filter((tool: ChatTool) => UnifiedPreferences.getBoolSync(toolKey(tool), false));
}

export function toolCallLimit(): number {
  return clampToolLimit(UnifiedPreferences.getNumberSync(CHAT_TOOL_LIMIT_KEY, TOOL_LIMIT_DEFAULT));
}

export function clampToolLimit(value: number): number {
  return Number.isInteger(value) && value >= 1 && value <= TOOL_LIMIT_MAX ? value : TOOL_LIMIT_DEFAULT;
}
