// 只接收默认全学期视图，忽略教务页面预留的隐藏空表模板。
function readGenchGrades(doc) {
  const visible = el => el.offsetWidth && el.offsetHeight && getComputedStyle(el).visibility === 'visible';
  const text = el => el?.innerText.trim() || '';
  const filter = [...doc.querySelectorAll('.selectize-input')].find(visible);
  if (!filter || !['...', '…', '全部', '全部学期', ''].includes(text(filter))) return '';
  const tables = [...doc.querySelectorAll('.table-wrapper table.student-grade-table')].filter(visible);
  if (!tables.length || tables.length > 32) return '';
  const terms = [];
  const heading = ['课程名称', '学分', '绩点', '成绩', '成绩明细'];
  for (const table of tables) {
    const header = table.tHead?.rows[0];
    const name = text(table.parentElement.querySelector('.semesterName'));
    if (!name || !header || header.cells.length !== heading.length ||
        !heading.every((label, i) => text(header.cells[i]) === label)) return '';
    const rows = [];
    for (const body of table.tBodies) {
      for (const row of body.rows) {
        if (row.cells.length !== 5 || !visible(row)) return '';
        const [course, credit, point, score, details] = row.cells;
        const title = course.querySelector('.course-name');
        if (!text(title) || !text(title.nextElementSibling)) return '';
        const parts = [...details.querySelectorAll('.subGradeProcess')].map(text).filter(Boolean);
        if (text(details) && !parts.length) parts.push(text(details));
        rows.push({name: text(title), info: text(title.nextElementSibling),
          credit: text(credit), point: text(point), score: text(score), details: parts});
      }
    }
    if (!rows.length) return '';
    terms.push({name, rows});
  }
  const summary = [...doc.querySelectorAll('span')].find(el => visible(el) && /^总平均绩点\s*[:：]/.test(text(el)));
  const gpa = text(summary).replace(/^总平均绩点\s*[:：]\s*/, '');
  return JSON.stringify({gpa, terms});
}
