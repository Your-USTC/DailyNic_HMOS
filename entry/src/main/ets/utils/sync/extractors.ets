/**
 * 手动导入页面与兜底路径共用的页面提取脚本。
 * 脚本本身不改动：手动页面在 WebView 内执行，兜底路径由 SyncFallbackPage 执行，
 * 两条路径的输出结构保持一致，后续解析与入库共用。
 */

export const timeTableQueryJS = `
function getWeekNumber(str) {
    const parts = str.replace(/[^0-9,-]/g, '').split(',');
    const result = [];
    for (const part of parts) {
        if (part.includes('-')) {
            const [start, end] = part.split('-').map(Number);
            for (let i = start; i <= end; i++) {
                result.push(i);
            }
        } else {
            result.push(Number(part));
        }
    }
    return result;
}

function getTimeTable() {
    const timeTable = document.evaluate(
        "/html/body/div[2]/div[3]/div/div/table",
        document,
        null,
        XPathResult.FIRST_ORDERED_NODE_TYPE,
        null).singleNodeValue;
    const rows = timeTable.getElementsByTagName("tr");
    const getClassesOfDay = dayNumber => {
        let classesOfDay = [];
        for (let i = 0; i < rows.length; i++) {
            if (rows[i].hasAttribute("class")) {
                const classesOfWeek = rows[i].getElementsByTagName("td");
                let count = 0;
                const target = Array.from(classesOfWeek).find(elem => {
                    if (!elem.hasAttribute("style")) { return ++count > ((dayNumber + 1) % 7); }
                    return false;
                })
                const classList = Array.from(target.querySelectorAll(".c")).map(element => ({
                    name: element.querySelector(".title").innerText,
                    teacher: Array.from(element.querySelectorAll(".teacher .name")).map(elem => elem.innerText).join(", "),
                    weekOfTerm: getWeekNumber(element.querySelector(".time .week").innerText),
                    timeSpan: getWeekNumber(element.querySelector(".timespan").innerText),
                    dayOfWeek: dayNumber,
                    location: element.querySelector(".classroom .name").innerText.trim(),
                    id: element.querySelector(".number").innerText
                }));
                classesOfDay.push(classList);
            }
        }
        return classesOfDay;
    };
    return ([0, 1, 2, 3, 4, 5, 6].map(i => getClassesOfDay(i)));
}

JSON.stringify(getTimeTable());
`

export const startTimeQueryJS = `
(() => {
  const startTime = new Date(document.getElementById('startDate').innerText);
  return startTime.setHours(0, 0, 0, 0);
})();
`

export const getSemesterNameJS = `
function getSemesterText() {
    const targetElement = document.querySelector('.selectize-input.items.full.has-options.has-items .item');
    // 检查元素是否存在
    if (targetElement) {
        // 获取元素内的文本内容
        const semesterText = targetElement.textContent.trim();
        return semesterText;
    } else {
        // 未找到目标元素
        return '自定义名称';
    }
}

// 调用函数执行获取操作
getSemesterText();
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
