import {
  addItem, updateItem, filterItems, TodoItem, TodoType, IndexedTodoItem, DEFAULT_PRIORITY
} from './TodoStorage';

/** 图书馆借阅条目的课程分类名，只处理该分类，避免触碰用户自建待办 */
export const LIBRARY_COURSE = '图书馆借阅';

/** 「当前借阅」页表格中的一本书 */
export interface LibraryBookInfo {
  title: string;
  author: string;
  borrowDate: string;
  dueTime: number | null;
  location: string;
  barcode: string;
}

/** 远程列表中已消失的旧条目如何处理 */
export type LibraryStaleMode = 'ask' | 'autoDone' | 'keep';

export interface LibraryApplyOptions {
  /** 已归还旧条目的处理方式 */
  staleMode: LibraryStaleMode;
  /** 第一次真正写库前调用，用于自动路径创建 .autobak 备份；无变化时不会触发 */
  beforeWrite?: () => void;
}

export interface LibraryApplyResult {
  added: number;
  updated: number;
  markedDone: number;
  stale: IndexedTodoItem[];
}

/** 显式复制一条 TodoItem（ArkTS 禁用 Object.assign 与无类型对象字面量） */
export function copyTodoItem(item: TodoItem): TodoItem {
  return {
    type: item.type,
    text: item.text,
    description: item.description,
    course: item.course,
    beginTime: item.beginTime,
    endTime: item.endTime,
    ddl: item.ddl,
    done: item.done,
    submitted: item.submitted,
    channels: item.channels,
    priority: item.priority,
    imagePaths: item.imagePaths?.slice()
  } as TodoItem;
}

/** 组装条目描述：馆藏地 ｜ 借阅日期 ｜ 责任者 ｜ 条码号 */
export function buildLibraryDescription(book: LibraryBookInfo): string {
  const parts: string[] = [];
  if (book.location !== undefined && book.location !== '') {
    parts.push(`馆藏地 ${book.location}`);
  }
  if (book.borrowDate !== undefined && book.borrowDate !== '') {
    parts.push(`借阅日期 ${book.borrowDate}`);
  }
  if (book.author !== undefined && book.author !== '') {
    parts.push(`责任者 ${book.author}`);
  }
  if (book.barcode !== undefined && book.barcode !== '') {
    parts.push(`条码号 ${book.barcode}`);
  }
  return parts.join(' | ');
}

/**
 * 把「当前借阅」列表合并进待办。
 * 远程仍有的书更新应还时间与描述并恢复未完成；新书新增条目；
 * 远程没有且未完成的旧条目按 staleMode 处理（弹窗询问 / 直接完成 / 保留）。
 * @param books 本次从 OPAC 取到的在借图书；为空视为异常，不做任何修改
 * @param options 旧条目处理方式
 */
export function applyBorrowedBooks(books: LibraryBookInfo[], options: LibraryApplyOptions): LibraryApplyResult {
  const result: LibraryApplyResult = { added: 0, updated: 0, markedDone: 0, stale: [] };
  if (books.length === 0) {
    return result;
  }
  const existing = filterItems((item: TodoItem): boolean => item.course === LIBRARY_COURSE);
  let backedUp = false;
  const ensureBackup = (): void => {
    if (backedUp) {
      return;
    }
    backedUp = true;
    const beforeWrite = options.beforeWrite;
    if (beforeWrite !== undefined) {
      beforeWrite();
    }
  };
  const importedTexts: string[] = [];
  books.forEach((book: LibraryBookInfo): void => {
    const title = (book.title ?? '').trim();
    if (title === '') {
      return;
    }
    const text = `归还《${title}》`;
    importedTexts.push(text);
    const description = buildLibraryDescription(book);
    let matchedIndex = -1;
    for (let i = 0; i < existing.length; i++) {
      if (existing[i].item.text.trim() === text) {
        matchedIndex = i;
        break;
      }
    }
    if (matchedIndex >= 0) {
      const copy = copyTodoItem(existing[matchedIndex].item);
      let dirty = false;
      if (book.dueTime !== null && book.dueTime !== undefined && copy.endTime !== book.dueTime) {
        copy.endTime = book.dueTime;
        dirty = true;
      }
      if (description !== '' && copy.description !== description) {
        copy.description = description;
        dirty = true;
      }
      // 重新出现在当前借阅中，说明此前标记为完成的条目需要恢复
      if (copy.done) {
        copy.done = false;
        dirty = true;
      }
      if (dirty) {
        ensureBackup();
        updateItem(existing[matchedIndex].index, copy);
        result.updated++;
      }
    } else {
      const item: TodoItem = {
        type: TodoType.Todo,
        text: text,
        course: LIBRARY_COURSE,
        done: false,
        submitted: false,
        channels: [],
        priority: DEFAULT_PRIORITY
      };
      if (book.dueTime !== null && book.dueTime !== undefined) {
        item.endTime = book.dueTime;
      }
      if (description !== '') {
        item.description = description;
      }
      ensureBackup();
      addItem(item);
      result.added++;
    }
  });
  existing.forEach((entry: IndexedTodoItem): void => {
    if (!entry.item.done && !importedTexts.includes(entry.item.text.trim())) {
      result.stale.push(entry);
    }
  });
  if (options.staleMode === 'autoDone') {
    result.stale.forEach((entry: IndexedTodoItem): void => {
      const copy = copyTodoItem(entry.item);
      copy.done = true;
      ensureBackup();
      updateItem(entry.index, copy);
      result.markedDone++;
    });
  }
  return result;
}
