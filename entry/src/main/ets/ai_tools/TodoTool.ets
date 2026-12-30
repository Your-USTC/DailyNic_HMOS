import * as TodoStorage from '../utils/TodoStorage';
import { ChatTool, ToolFunction, ToolProperty } from './ChatTool';

const properties: Record<string, ToolProperty> = {};
properties['type'] = {
  type: 'string',
  description: 'all 返回待办事项和作业，todo 只看待办事项，assignment 只看作业，默认 all',
  enum: ['all', 'todo', 'assignment']
};
properties['include_done'] = { type: 'boolean', description: '是否包含已完成条目，默认 false' };

export function itemLine(item: TodoStorage.TodoItem): string {
  const assignment = item.type === TodoStorage.TodoType.Assignment;
  const parts: string[] = [assignment ? '作业' : '待办', item.text];
  if (item.course) parts.push(item.course);
  if (assignment) {
    if (item.ddl !== undefined) parts.push('DDL ' + TodoStorage.formatTodoTime(item.ddl));
    parts.push(item.submitted ? '已提交' : '未提交');
  } else {
    if (item.beginTime !== undefined) parts.push('始 ' + TodoStorage.formatTodoTime(item.beginTime));
    if (item.endTime !== undefined) parts.push('止 ' + TodoStorage.formatTodoTime(item.endTime));
  }
  parts.push('重要度 ' + (item.priority ?? TodoStorage.DEFAULT_PRIORITY));
  if (item.done) parts.push('已完成');
  if (item.description) parts.push(item.description);
  return parts.join(' | ');
}

export class TodoTool implements ChatTool {
  title: string = '待办与作业';
  definition: ToolFunction = {
    name: 'todos',
    description: '查询本地待办事项和作业：内容、课程、截止时间、重要度和提交状态。图书馆借阅也记在待办里。',
    parameters: { type: 'object', properties: properties, required: [], additionalProperties: false }
  };

  async execute(args: Record<string, Object>): Promise<string> {
    const type = typeof args['type'] === 'string' ? args['type'] as string : 'all';
    if (type !== 'all' && type !== 'todo' && type !== 'assignment') return 'type 只能是 all、todo 或 assignment';
    const includeDone = args['include_done'] === true;
    const items = TodoStorage.getItems()
      .filter((item: TodoStorage.TodoItem): boolean => {
        if (!includeDone && item.done) return false;
        if (type === 'todo') return item.type === TodoStorage.TodoType.Todo;
        if (type === 'assignment') return item.type === TodoStorage.TodoType.Assignment;
        return true;
      })
      .sort((a: TodoStorage.TodoItem, b: TodoStorage.TodoItem): number =>
        TodoStorage.getEffectiveTime(a) - TodoStorage.getEffectiveTime(b));
    if (!items.length) return '没有符合条件的待办或作业';
    return items.map((item: TodoStorage.TodoItem): string => itemLine(item)).join('\n');
  }
}
