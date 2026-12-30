import UnifiedPreferences from '../utils/UnifyPreference';
import { ChatTool } from './ChatTool';
import { LocalTimeTool } from './LocalTimeTool';
import { ScheduleTool } from './ScheduleTool';
import { ExamTool } from './ExamTool';
import { TodoTool } from './TodoTool';
import { TodoEditTool } from './TodoEditTool';

export const chatTools: ChatTool[] = [new LocalTimeTool(), new ScheduleTool(), new ExamTool(), new TodoTool(),
  new TodoEditTool()];

export function toolKey(tool: ChatTool): string {
  return 'chat_tool_enabled_' + tool.definition.name;
}

export function enabledTools(): ChatTool[] {
  return chatTools.filter((tool: ChatTool) => UnifiedPreferences.getBoolSync(toolKey(tool), false));
}
