import * as ScheduleStorage from '../utils/ScheduleStorage';
import { classAttribute, commonClassTime, semesterAttribute } from '../constants/ScheduleSources';
import { ChatTool, ToolFunction, ToolProperty } from './ChatTool';

const DAY_MS = 24 * 60 * 60 * 1000;
const DAY_NAMES: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

const properties: Record<string, ToolProperty> = {};
properties['date'] = { type: 'string', description: '日期，格式 YYYY-MM-DD，默认今天' };
properties['scope'] = { type: 'string', description: 'day 只返回当天课程，week 返回整周课程，默认 day', enum: ['day', 'week'] };

function startOfDay(time: number): number {
  const date = new Date(time);
  date.setHours(0, 0, 0, 0);
  return date.getTime();
}

function parseDate(value: string): number {
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(value.trim());
  if (!match) return NaN;
  const year = Number(match[1]);
  const month = Number(match[2]) - 1;
  const day = Number(match[3]);
  const date = new Date(year, month, day);
  if (date.getFullYear() !== year || date.getMonth() !== month || date.getDate() !== day) return NaN;
  return date.getTime();
}

function firstSection(course: classAttribute): number {
  return course.timeSpan.slice().sort((a: number, b: number) => a - b)[0];
}

function sectionText(course: classAttribute): string {
  const span = course.timeSpan.slice().sort((a: number, b: number) => a - b);
  const first = span[0];
  const last = span[span.length - 1];
  if (first < 1 || last >= commonClassTime.length) return `第 ${first}-${last} 节`;
  return `第 ${first}-${last} 节 ${commonClassTime[first][0]}-${commonClassTime[last][1]}`;
}

function courseLine(course: classAttribute): string {
  const parts: string[] = [`${DAY_NAMES[course.dayOfWeek]} ${sectionText(course)}`, course.name];
  if (course.teacher) parts.push(course.teacher);
  if (course.location) parts.push(course.location);
  return parts.join(' | ');
}

export class ScheduleTool implements ChatTool {
  title: string = '课表';
  definition: ToolFunction = {
    name: 'schedule',
    description: '查询本地课表：某天或某周的课程名称、上课时间、地点和教师。使用首页默认学期。',
    parameters: { type: 'object', properties: properties, required: [], additionalProperties: false }
  };

  async execute(args: Record<string, Object>): Promise<string> {
    const scope = typeof args['scope'] === 'string' ? args['scope'] as string : 'day';
    if (scope !== 'day' && scope !== 'week') return 'scope 只能是 day 或 week';
    const raw = typeof args['date'] === 'string' ? args['date'] as string : '';
    const target = raw ? parseDate(raw) : startOfDay(Date.now());
    if (Number.isNaN(target)) return 'date 格式应为 YYYY-MM-DD';
    const semesters = ScheduleStorage.getSemesters();
    if (!semesters.length) return '本地没有课表数据';
    const semester: semesterAttribute = semesters[ScheduleStorage.getDefaultSemester()] ?? semesters[0];
    const week = Math.floor((target - startOfDay(semester.beginTime)) / (7 * DAY_MS)) + 1;
    if (week < 1 || (semester.totalWeekNum > 0 && week > semester.totalWeekNum)) {
      return `第 ${week} 周不在学期「${semester.name}」范围内（共 ${semester.totalWeekNum} 周）`;
    }
    const day = new Date(target).getDay();
    const courses = ScheduleStorage.getCourses(semester.createTime)
      .filter((course: classAttribute): boolean => course.weekOfTerm.includes(week) &&
        (scope === 'week' || course.dayOfWeek === day))
      .sort((a: classAttribute, b: classAttribute): number => a.dayOfWeek - b.dayOfWeek ||
        firstSection(a) - firstSection(b));
    const header = `${semester.name} 第 ${week} 周` + (scope === 'day' ? `（${DAY_NAMES[day]}）` : '');
    if (!courses.length) return `${header}：没有课程`;
    return [header, ...courses.map((course: classAttribute): string => courseLine(course))].join('\n');
  }
}
