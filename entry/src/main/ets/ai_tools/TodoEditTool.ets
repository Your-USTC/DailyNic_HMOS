import * as TodoStorage from '../utils/TodoStorage';
import { ChatTool, ToolFunction, ToolProperty } from './ChatTool';
import { itemLine } from './TodoTool';

const properties: Record<string, ToolProperty> = {};
properties['action'] = {
  type: 'string',
  description: 'create 新增条目，update 修改已有条目，delete 删除已有条目',
  enum: ['create', 'update', 'delete']
};
properties['target'] = { type: 'string', description: 'update/delete 用：条目的完整文字，精确匹配；与 index 二选一' };
properties['index'] = { type: 'integer', description: 'update/delete 用：条目序号，文字重复时改用它消除歧义' };
properties['type'] = { type: 'string', description: 'todo 待办事项，assignment 作业，默认 todo', enum: ['todo', 'assignment'] };
properties['text'] = { type: 'string', description: '条目文字，新增时必填' };
properties['description'] = { type: 'string', description: '补充描述，空字符串表示清空' };
properties['course'] = { type: 'string', description: '课程名，空字符串表示清空' };
properties['begin_time'] = { type: 'string', description: '待办开始时间，本地时间 YYYY-MM-DD HH:mm，空字符串表示清空' };
properties['end_time'] = { type: 'string', description: '待办结束时间，本地时间 YYYY-MM-DD HH:mm，空字符串表示清空' };
properties['ddl'] = { type: 'string', description: '作业截止时间，本地时间 YYYY-MM-DD HH:mm，空字符串表示清空' };
properties['priority'] = { type: 'integer', description: '重要度 0-10，数值越大越重要' };
properties['done'] = { type: 'boolean', description: '是否已完成' };
properties['submitted'] = { type: 'boolean', description: '作业是否已提交' };

function argText(args: Record<string, Object>, key: string): string | undefined {
  const value = args[key];
  return typeof value === 'string' ? value as string : undefined;
}

function argFlag(args: Record<string, Object>, key: string): boolean | undefined {
  const value = args[key];
  return typeof value === 'boolean' ? value as boolean : undefined;
}

/** 'YYYY-MM-DD' 或 'YYYY-MM-DD HH:mm'（本地时间）→ 毫秒时间戳，非法返回 NaN */
function parseTime(value: string): number {
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](\d{1,2}):(\d{1,2}))?$/.exec(value.trim());
  if (!match) return NaN;
  const year = Number(match[1]);
  const month = Number(match[2]) - 1;
  const day = Number(match[3]);
  const hour = match[4] === undefined ? 0 : Number(match[4]);
  const minute = match[5] === undefined ? 0 : Number(match[5]);
  if (hour > 23 || minute > 59) return NaN;
  const date = new Date(year, month, day, hour, minute, 0);
  if (date.getFullYear() !== year || date.getMonth() !== month || date.getDate() !== day) return NaN;
  return date.getTime();
}

/** 定位 update/delete 的目标条目；歧义或找不到时返回说明文字 */
function locate(args: Record<string, Object>): TodoStorage.IndexedTodoItem | string {
  const data = TodoStorage.getItems();
  const rawIndex = args['index'];
  if (typeof rawIndex === 'number') {
    const index = rawIndex as number;
    if (!Number.isInteger(index) || index < 0 || index >= data.length) {
      return `index 无效，当前共 ${data.length} 条条目`;
    }
    return { index: index, item: data[index] };
  }
  const target = argText(args, 'target');
  if (target === undefined || target.trim() === '') return '需要提供 target（条目文字）或 index';
  const matches: TodoStorage.IndexedTodoItem[] = [];
  data.forEach((item: TodoStorage.TodoItem, index: number): void => {
    if (item.text === target.trim()) matches.push({ index: index, item: item });
  });
  if (!matches.length) return `没有文字为「${target.trim()}」的条目`;
  if (matches.length > 1) {
    const lines = matches.map((entry: TodoStorage.IndexedTodoItem): string =>
      `${entry.index} | ${itemLine(entry.item)}`);
    return `有 ${matches.length} 条文字相同的条目，请改用 index：\n${lines.join('\n')}`;
  }
  return matches[0];
}

/** 按参数组装条目：base 为 undefined 表示新增，否则在其副本上只改动出现的字段 */
function buildItem(args: Record<string, Object>, base: TodoStorage.TodoItem | undefined): TodoStorage.TodoItem | string {
  const item: TodoStorage.TodoItem = base === undefined ? {
    type: TodoStorage.TodoType.Todo,
    text: '',
    done: false,
    submitted: false,
    channels: []
  } : {
    type: base.type,
    text: base.text,
    description: base.description,
    course: base.course,
    beginTime: base.beginTime,
    endTime: base.endTime,
    ddl: base.ddl,
    done: base.done,
    submitted: base.submitted,
    channels: (base.channels ?? []).slice(),
    priority: base.priority,
    imagePaths: base.imagePaths?.slice()
  };

  const rawType = argText(args, 'type');
  if (rawType !== undefined) {
    if (rawType !== 'todo' && rawType !== 'assignment') return 'type 只能是 todo 或 assignment';
    const next = rawType === 'assignment' ? TodoStorage.TodoType.Assignment : TodoStorage.TodoType.Todo;
    if (next !== item.type) {
      item.type = next;
      if (next === TodoStorage.TodoType.Assignment) {
        item.beginTime = undefined;
        item.endTime = undefined;
      } else {
        item.ddl = undefined;
        item.submitted = false;
        item.channels = [];
      }
    }
  }

  const text = argText(args, 'text');
  if (text !== undefined) {
    if (text.trim() === '') return 'text 不能为空';
    item.text = text.trim();
  }
  if (item.text === '') return '新增条目必须提供 text';

  const description = argText(args, 'description');
  if (description !== undefined) item.description = description.trim() === '' ? undefined : description.trim();
  const course = argText(args, 'course');
  if (course !== undefined) item.course = course.trim() === '' ? undefined : course.trim();

  const assignment = item.type === TodoStorage.TodoType.Assignment;
  if (assignment) {
    if (argText(args, 'begin_time') !== undefined || argText(args, 'end_time') !== undefined) {
      return '作业使用 ddl，不接受 begin_time 或 end_time';
    }
    const ddl = argText(args, 'ddl');
    if (ddl !== undefined) {
      if (ddl.trim() === '') {
        item.ddl = undefined;
      } else {
        const time = parseTime(ddl);
        if (Number.isNaN(time)) return 'ddl 格式应为 YYYY-MM-DD HH:mm';
        item.ddl = time;
      }
    }
  } else {
    if (argText(args, 'ddl') !== undefined) return '待办使用 begin_time 或 end_time，不接受 ddl';
    const begin = argText(args, 'begin_time');
    if (begin !== undefined) {
      if (begin.trim() === '') {
        item.beginTime = undefined;
      } else {
        const time = parseTime(begin);
        if (Number.isNaN(time)) return 'begin_time 格式应为 YYYY-MM-DD HH:mm';
        item.beginTime = time;
      }
    }
    const end = argText(args, 'end_time');
    if (end !== undefined) {
      if (end.trim() === '') {
        item.endTime = undefined;
      } else {
        const time = parseTime(end);
        if (Number.isNaN(time)) return 'end_time 格式应为 YYYY-MM-DD HH:mm';
        item.endTime = time;
      }
    }
    if (item.beginTime !== undefined && item.endTime !== undefined && item.beginTime > item.endTime) {
      return 'begin_time 不能晚于 end_time';
    }
  }

  const rawPriority = args['priority'];
  if (typeof rawPriority === 'number') {
    const priority = rawPriority as number;
    if (!Number.isInteger(priority) || priority < 0 || priority > TodoStorage.MAX_PRIORITY) {
      return `priority 必须是 0 到 ${TodoStorage.MAX_PRIORITY} 的整数`;
    }
    item.priority = priority;
  }

  const done = argFlag(args, 'done');
  if (done !== undefined) item.done = done;
  const submitted = argFlag(args, 'submitted');
  if (submitted !== undefined) {
    if (!assignment) return 'submitted 只对作业有效';
    item.submitted = submitted;
  }

  return item;
}

export class TodoEditTool implements ChatTool {
  title: string = '待办编辑';
  definition: ToolFunction = {
    name: 'todo_edit',
    description: '新增、修改或删除本地待办事项与作业。修改和删除用 target（条目文字）或 index 定位，' +
      '只改动本次给出的字段，附图与提交渠道保持不变。时间为本地时间，换算相对时间前先调用 local_time。',
    parameters: { type: 'object', properties: properties, required: ['action'], additionalProperties: false }
  };

  async execute(args: Record<string, Object>): Promise<string> {
    const action = argText(args, 'action');
    if (action !== 'create' && action !== 'update' && action !== 'delete') {
      return 'action 只能是 create、update 或 delete';
    }
    if (action === 'create') {
      const created = buildItem(args, undefined);
      if (typeof created === 'string') return created;
      TodoStorage.addItem(created);
      return '已新增：' + itemLine(created);
    }
    const found = locate(args);
    if (typeof found === 'string') return found;
    if (action === 'delete') {
      TodoStorage.removeItem(found.index);
      return '已删除：' + itemLine(found.item);
    }
    const updated = buildItem(args, found.item);
    if (typeof updated === 'string') return updated;
    TodoStorage.updateItem(found.index, updated);
    return '已更新：' + itemLine(updated);
  }
}
