import * as ExamStorage from '../utils/ExamStorage';
import { ChatTool, ToolFunction, ToolProperty } from './ChatTool';

const properties: Record<string, ToolProperty> = {};
properties['scope'] = {
  type: 'string',
  description: 'upcoming 只返回尚未结束的考试，all 返回全部，默认 upcoming',
  enum: ['upcoming', 'all']
};

function examLine(exam: ExamStorage.examAttribute): string {
  const parts: string[] = [exam.date, exam.name];
  if (exam.type) parts.push(exam.type);
  const place = [exam.campus, exam.building, exam.classroom].filter((part: string): boolean => part !== '').join(' ');
  if (place) parts.push(place);
  if (exam.info) parts.push(exam.info);
  return parts.join(' | ');
}

export class ExamTool implements ChatTool {
  title: string = '考试安排';
  definition: ToolFunction = {
    name: 'exams',
    description: '查询本地考试安排：时间、考场、校区和考试类型。',
    parameters: { type: 'object', properties: properties, required: [], additionalProperties: false }
  };

  async execute(args: Record<string, Object>): Promise<string> {
    const scope = typeof args['scope'] === 'string' ? args['scope'] as string : 'upcoming';
    if (scope !== 'upcoming' && scope !== 'all') return 'scope 只能是 upcoming 或 all';
    const now = Date.now();
    const exams = ExamStorage.getExams().slice()
      .sort((a: ExamStorage.examAttribute, b: ExamStorage.examAttribute): number => a.beginTimeStamp - b.beginTimeStamp);
    const picked = scope === 'all' ? exams :
      exams.filter((exam: ExamStorage.examAttribute): boolean => (exam.endTimeStamp || exam.beginTimeStamp) >= now);
    if (!picked.length) return scope === 'all' ? '本地没有考试安排' : '没有尚未结束的考试';
    return picked.map((exam: ExamStorage.examAttribute): string => examLine(exam)).join('\n');
  }
}
