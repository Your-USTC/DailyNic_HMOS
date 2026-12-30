import UnifiedPreferences from '../utils/UnifyPreference';
import { ChatTool } from './ChatTool';
import { LocalTimeTool } from './LocalTimeTool';

export const chatTools: ChatTool[] = [new LocalTimeTool()];

export function toolKey(tool: ChatTool): string {
  return 'chat_tool_enabled_' + tool.definition.name;
}

export function enabledTools(): ChatTool[] {
  return chatTools.filter((tool: ChatTool) => UnifiedPreferences.getBoolSync(toolKey(tool), false));
}
