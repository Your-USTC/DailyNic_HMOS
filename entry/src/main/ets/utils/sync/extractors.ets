/**
 * 手动导入页面与兜底路径共用的页面提取脚本。
 * 脚本本身不改动：手动页面在 WebView 内执行，兜底路径由 SyncFallbackPage 执行，
 * 两条路径的输出结构保持一致，后续解析与入库共用。
 */

/**
 * 教务课表页（PC / 移动同源）新版提取脚本。
 *
 * 页面不再由服务端渲染课程表格：学期列表、当前学期与 studentId 注入在
 * window.CT_CONFIG（移动模板）或 #allSemesters / 内嵌 semesters（PC 模板）里，
 * 课表数据统一从 /for-std/course-table/semester/{semesterId}/print-data/{studentId} 获取。
 * fetch 是异步的：本脚本只发起请求并把结果写到 window.__ctImportResult，
 * 由 courseTableImportResultJS 轮询取回。
 */
export const courseTableImportJS = `
(() => {
  const token = (window.__ctImportSeq || 0) + 1;
  window.__ctImportSeq = token;
  window.__ctImportResult = null;

  const finish = (result) => {
    if (window.__ctImportSeq === token) {
      window.__ctImportResult = JSON.stringify(result);
    }
  };
  const fail = (message) => finish({ ok: false, error: message, semesterName: '', startTime: 0, printData: '' });
  const text = (value) => value === null || value === undefined ? '' : String(value).trim();
  const semesterLabel = (item) => text(item.name) || text(item.nameZh) || text(item.nameEn);
  const toStartTime = (dateText) => {
    const match = /^(\\d{4})-(\\d{1,2})-(\\d{1,2})/.exec(text(dateText));
    return match === null ? 0 : new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3])).getTime();
  };

  try {
    const config = window.CT_CONFIG;
    let studentId = '';
    let semesterId = '';
    let semesterName = '';
    let startDate = '';

    if (config && config.semestersJson) {
      // 移动模板：学期列表与当前学期由服务端注入 CT_CONFIG
      let semesters = [];
      try {
        semesters = JSON.parse(config.semestersJson) || [];
      } catch (error) {
        semesters = [];
      }
      studentId = text(config.printId) || text(config.dataId);
      const picker = document.querySelector('.ct-picker__semname');
      const shownName = text(picker ? picker.textContent : '');
      const subTitle = text(document.getElementById('ctSubTitle') ? document.getElementById('ctSubTitle').textContent : '');
      let current = null;
      // 副标题随视图渲染刷新；选择面板里的名称可能停留在上次打开时的值，优先用副标题匹配
      for (let i = 0; i < semesters.length; i++) {
        const label = semesterLabel(semesters[i]);
        if (label !== '' && subTitle !== '' && subTitle.indexOf(label) === 0) {
          current = semesters[i];
          break;
        }
      }
      if (current === null) {
        for (let i = 0; i < semesters.length; i++) {
          const label = semesterLabel(semesters[i]);
          if (label !== '' && label === shownName) {
            current = semesters[i];
            break;
          }
        }
      }
      if (current === null) {
        for (let i = 0; i < semesters.length; i++) {
          if (String(semesters[i].id) === String(config.currentSemesterId)) {
            current = semesters[i];
            break;
          }
        }
      }
      if (current !== null) {
        semesterId = text(current.id);
        semesterName = semesterLabel(current);
        startDate = text(current.startDate);
      }
    } else {
      // PC 模板：学期下拉 + 内嵌 semesters
      const select = document.getElementById('allSemesters');
      if (select && select.options.length > 0) {
        const option = select.options[select.selectedIndex >= 0 ? select.selectedIndex : 0];
        semesterId = text(option.value);
        semesterName = text(option.textContent);
      }
      const html = document.documentElement.outerHTML;
      let infoMatch = /\\/for-std\\/course-table\\/info\\/(\\d+)/.exec(location.href);
      if (infoMatch === null) {
        infoMatch = /\\/for-std\\/course-table\\/info\\/(\\d+)/.exec(html);
      }
      if (infoMatch !== null) {
        studentId = infoMatch[1];
      }
      if (studentId === '') {
        const idMatch = /var\\s+studentId\\s*=\\s*(\\d+)/.exec(html) || /var\\s+dataId\\s*=\\s*(\\d+)/.exec(html);
        if (idMatch !== null) {
          studentId = idMatch[1];
        }
      }
      let semesters = null;
      if (typeof window.semesters !== 'undefined' && Array.isArray(window.semesters)) {
        semesters = window.semesters;
      } else {
        const embedded = /var\\s+semesters\\s*=\\s*JSON\\.parse\\(\\s*'([\\s\\S]*?)'\\s*\\)/.exec(html);
        if (embedded !== null) {
          const raw = embedded[1].replace(/\\\\([\\s\\S])/g, function (match, ch) {
            return ch === "\\\\" || ch === "'" || ch === '"' ? ch : match;
          });
          try {
            semesters = JSON.parse(raw);
          } catch (error) {
            semesters = null;
          }
        }
      }
      if (Array.isArray(semesters)) {
        for (let i = 0; i < semesters.length; i++) {
          if (String(semesters[i].id) === semesterId) {
            if (semesterName === '') {
              semesterName = semesterLabel(semesters[i]);
            }
            startDate = text(semesters[i].startDate);
            break;
          }
        }
      }
      if (startDate === '') {
        const startEl = document.getElementById('startDate');
        startDate = text(startEl ? startEl.textContent : '');
      }
    }

    if (studentId === '' || semesterId === '') {
      fail('未能识别当前学期或学号，请确认已登录并进入课表页面');
      return;
    }
    if (semesterName === '') {
      semesterName = '自定义名称';
    }
    const printPrefix = config && config.PRINT_PREFIX ? config.PRINT_PREFIX : '/for-std/course-table/semester';
    const printUrl = printPrefix + '/' + encodeURIComponent(semesterId) + '/print-data/' +
      encodeURIComponent(studentId) + '?weekIndex=';
    fetch(printUrl, { credentials: 'same-origin', cache: 'no-store' })
      .then((response) => {
        if (!response.ok) {
          fail('课表数据返回 ' + response.status);
          return null;
        }
        return response.json();
      })
      .then((data) => {
        if (data === null) {
          return;
        }
        const activities = data && data.studentTableVm && data.studentTableVm.activities;
        if (!Array.isArray(activities) || activities.length === 0) {
          fail('课表数据为空或结构已变化');
          return;
        }
        const slim = activities.map((activity) => ({
          lessonCode: activity.lessonCode,
          courseName: activity.courseName,
          weekday: activity.weekday,
          startUnit: activity.startUnit,
          endUnit: activity.endUnit,
          room: activity.room,
          customPlace: activity.customPlace,
          building: activity.building,
          weeksArray: activity.weeksArray,
          weeksStr: activity.weeksStr,
          credits: activity.credits,
          teacherDeepVms: (activity.teacherDeepVms || []).map((teacher) => ({
            person: { nameZh: teacher && teacher.person ? teacher.person.nameZh : '' }
          }))
        }));
        finish({
          ok: true,
          error: '',
          semesterName: semesterName,
          startTime: toStartTime(startDate),
          printData: JSON.stringify({ studentTableVm: { activities: slim } })
        });
      })
      .catch((error) => {
        fail('课表数据请求失败：' + String(error));
      });
  } catch (error) {
    fail('读取课表页面失败：' + String(error));
  }
})();
`

/** 取回 courseTableImportJS 写入的结果；尚未完成时返回 'null' */
export const courseTableImportResultJS = `
window.__ctImportResult || 'null'
`

export const examInfoQueryJS = `
(() => {
    const examInfoTable = document.querySelector('#table-content');
    if (examInfoTable == null) {return null;}
    return Array.from(document.querySelectorAll('#exams tbody tr')).map(
        tr => {
            const trCells = tr.cells;
            return ({
                id: trCells[0].innerText,
                type: trCells[1].innerText,
                name: trCells[2].innerText,
                date: trCells[3].innerText,
                classroom: trCells[4].innerText,
                building: trCells[5].innerText,
                campus: trCells[6].innerText,
                info: trCells[7].innerText
            })
        }
    )
})()
`

/**
 * 从汇文 OPAC v5.7「当前借阅」页提取借阅列表。
 * 表格 #tableSort 的每个数据行依次为：条码号、题名/责任者、借阅日期、
 * 应还日期、续借量、馆藏地、附件、续借按钮。
 * 不在该页面时返回 null，无在借图书时返回空数组。
 */
export const borrowQueryJS = `
(() => {
    const table = document.getElementById('tableSort');
    if (!table) { return null; }
    const books = [];
    const rows = Array.from(table.rows).filter(tr => tr.querySelector('td') !== null);
    for (let i = 0; i < rows.length; i++) {
        const cells = rows[i].querySelectorAll('td');
        if (cells.length < 6) { continue; }
        const fullText = (cells[1].innerText || '').replace(/\\u00a0/g, ' ').trim();
        const link = cells[1].querySelector('a');
        const title = (link ? link.innerText : fullText).trim();
        if (title === '') { continue; }
        let author = '';
        const slash = fullText.lastIndexOf(' / ');
        if (slash >= 0) { author = fullText.slice(slash + 3).trim(); }
        const borrowDate = (cells[2].innerText || '').trim();
        const dueText = (cells[3].innerText || '').trim();
        const dm = dueText.match(/(\\d{4})-(\\d{1,2})-(\\d{1,2})/);
        const dueTime = dm
            ? new Date(Number(dm[1]), Number(dm[2]) - 1, Number(dm[3]), 23, 59).getTime()
            : null;
        books.push({
            title: title,
            author: author,
            borrowDate: borrowDate,
            dueTime: dueTime,
            location: (cells[5].innerText || '').trim(),
            barcode: (cells[0].innerText || '').trim()
        });
    }
    return JSON.stringify(books);
})()
`
