// node --test test/gench_import_html_test.mjs；可用 CHROME 指定 Chrome / Chromium 路径。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

const readPage = () => fs.readFileSync(new URL('../tool/gench_import.html', import.meta.url), 'utf8');

test('离线单文件只有一个共享表格解析器，禁止请求外部资源', () => {
  const page = readPage();
  assert.match(page, /Content-Security-Policy" content="default-src 'none';/);
  assert.doesNotMatch(page, /<script[^>]+src=|<link\s|\bfetch\(/i);
  assert.equal(page.split('// BEGIN GENCH TABLE').length, 2);
  assert.match(page, /\/\/ BEGIN GENCH TABLE\s+function extractGenchCells\(table\)[\s\S]+?\n\/\/ END GENCH TABLE/);
});

// 只在临时目录的页面副本内执行，用真正的 DOM、剪贴板事件和日期控件测试。
function exercisePage() {
  const header = '<tr><th colspan="2"></th>' +
    [...'日一二三四五六'].map(day => '<th>星期 ' + day + '</th>').join('') + '</tr>';
  const lesson = '<div>示例代数<br>4531</div><p>(3~4,6~18周) (1-2节 8:20-9:50) 临港校区 三教106 李老师</p><div>示例班</div>';
  const more = '<div>示例体育</div><div>1234<br>(3,7~17(单)周) (1-2节 8:20-9:50) 示例场馆</div>';
  const rows = '<tr><th rowspan="2">上午</th><th>1</th><td>&nbsp;</td><td></td><td rowspan="2">' +
    lesson + more + '</td><td colspan="4"></td></tr>' +
    '<tr><th>2</th><td></td><td></td><td>' + lesson + '</td><td colspan="3"></td></tr>';
  const wrap = body => '<table><thead>' + header + '</thead><tbody>' + body + '</tbody></table>';
  const paste = html => {
    const clipboardData = new DataTransfer();
    clipboardData.setData('text/html', html);
    document.querySelector('#paste').dispatchEvent(new ClipboardEvent('paste', {clipboardData, bubbles: true, cancelable: true}));
  };
  const output = document.querySelector('#output');
  const start = document.querySelector('#start');
  const check = (ok, name) => { if (!ok) throw Error(name); };
  const table = wrap(rows);
  const regular = '<table><tr><td></td>' +
    [...'一二三四五六日'].map(day => '<td>星期' + day + '</td>').join('') + '</tr>' +
    Array.from({length: 14}, (_, index) => '<tr><td>' + (index + 1) + '</td>' +
      (index % 2 ? '' : '<td rowspan="2"></td>'.repeat(6) + '<td rowspan="2">' + lesson + '</td>') + '</tr>').join('') +
    '</table>';
  paste(regular);
  const sunday = JSON.parse(output.value).cells;
  check(sunday.length === 7 && sunday.every(cell => cell.day === 7), '14 节，末列周日，每两行合并');
  paste(regular.replaceAll('rowspan="2"', 'rowspan="0"').replace(/<tr><td>3<\/td>[\s\S]*$/, '</table>'));
  check(JSON.parse(output.value).cells[0].day === 7, 'rowspan=0 持续到本行组最后一行');
  paste('<table><tr><td>其他内容</td></tr></table>' + table);
  const initial = JSON.parse(output.value);
  check(initial.start === '2026-09-07', '默认日期');
  check(initial.cells.length === 2 && initial.cells[0].day === 2 && initial.cells[1].day === 3, '星期顺序及合并行');
  check(initial.cells[0].text === '示例代数\n4531\n(3~4,6~18周) (1-2节 8:20-9:50) 临港校区 三教106 李老师\n示例班\n示例体育\n1234\n(3,7~17(单)周) (1-2节 8:20-9:50) 示例场馆', '多门课的换行');
  start.value = '2027-03-01';
  start.dispatchEvent(new Event('input'));
  check(JSON.parse(output.value).start === '2027-03-01', '编辑开学日');
  start.value = '';
  start.dispatchEvent(new Event('input'));
  check(output.value === '', '不导出无日期的课表');
  start.value = '1999-09-06';
  start.dispatchEvent(new Event('input'));
  check(output.value === '', '不导出超出应用年份范围的课表');
  start.value = '2026-09-07';
  start.dispatchEvent(new Event('input'));
  const live = document.createElement('div');
  live.innerHTML = '<div class="eams-page-header"><span class="page-header-title">示例（0123456）</span></div>';
  check(readGenchStudentId(live) === '', '未显示抬头');
  document.body.append(live);
  check(readGenchStudentId(live) === '0123456', '从唯一的课表抬头读取，保留前导零');
  live.innerHTML += live.innerHTML;
  check(readGenchStudentId(live) === '', '抬头不唯一');
  live.innerHTML = '<div class="eams-page-header"><span class="page-header-title">学生成绩</span></div>示例(1234567)';
  check(readGenchStudentId(live) === '', '不猜测正文中的学号');
  live.innerHTML = table;
  document.body.append(live);
  check(JSON.stringify(extractGenchCells(live.querySelector('table'))) === JSON.stringify(initial.cells), '实时表格');
  live.innerHTML = '<span>学期起始日期: &nbsp;2026-09-07</span><div class="selectize-input">全部周次</div>' +
    '<aside>全部周次</aside>' +
    '<input type="checkbox" id="hasExperiment" checked>' + regular;
  const current = JSON.parse(readGenchTimetable(live));
  check(current.start === '2026-09-07' && current.cells.length === 7, '教务全周课表直接读取');
  live.querySelector('input').checked = false;
  check(!readGenchTimetable(live), '不把排除实验的视图当成完整课表');
  live.querySelector('input').checked = true;
  live.querySelector('div').textContent = '第 2 周';
  check(!readGenchTimetable(live), '只读全部周次');
  live.querySelector('div').textContent = '全部周次';
  live.querySelector('table').outerHTML = regular.replaceAll(lesson, '');
  check(!readGenchTimetable(live), '空表等待教务数据返回');
  live.querySelector('table').outerHTML = regular;
  check(JSON.parse(readGenchTimetable(live)).cells.length === 7, '数据返回后自动继续');
  live.querySelector('table').deleteRow(-1);
  check(!readGenchTimetable(live), '未加载完的课表不可自动保存');
  for (const invalid of [
    '', '只有文本', table + table, table.replace('星期 日', '星期 一'),
    regular.replace('<td></td>', '<td colspan="0"></td>'), regular.replace('rowspan="2"', 'rowspan="2x"'),
    table.replace('<td>&nbsp;</td>', ''), table.replace('rowspan="2"', 'rowspan="4"'),
    table.replace('<td colspan="4"></td>', '<td colspan="4">不能横跨多天</td>'),
    table.replace('<td></td><td></td>', '<td colspan="3"></td>'),
    table.replaceAll(lesson, '').replace(more, ''),
  ]) {
    paste(table);
    check(output.value, '重试恢复');
    paste(invalid);
    check(!output.value && document.querySelector('#copy').disabled, '拒绝错误表格，清除上次输出：' + invalid);
  }
  paste(table.replace('示例代数', '示例代数<script>window.bad=1;<\/script><img id="pasted" src="data:," onerror="window.bad=1">'));
  check(!window.bad && !document.querySelector('#pasted') && JSON.parse(output.value).cells[0].text === initial.cells[0].text, '不渲染剪贴板内容');
  document.querySelector('#clear').click();
  check(!output.value && document.querySelector('#copy').disabled, '清空');
}

function exercisePortal() {
  const page = new URL('https://my.gench.edu.cn/FAP5.Portal/pc2.html?rnd=123');
  const check = (ok, name) => { if (!ok) throw Error(name); };
  document.body.innerHTML = '<div class="portalLink">教学培养</div>' +
    '<div class="portalLink" hidden>教学培养</div><strong>教务系统</strong>';
  const menu = document.querySelector('.portalLink');
  let taps = 0;
  menu.onclick = () => taps++;
  advanceGenchPortal(0, new URL('https://my.gench.edu.cn/FAP5.IdentityServer/SignIn2.html'));
  advanceGenchPortal(0, new URL('https://other.gench.edu.cn/FAP5.Portal/pc2.html'));
  check(!taps, '不在登录页或其他域名操作');
  check(advanceGenchPortal(0, page) === 1 && taps === 1, '点击教学培养');
  check(advanceGenchPortal(1, page) === 1 && taps === 1, '异步展开不重复点击');
  document.body.insertAdjacentHTML('beforeend', '<div class="t-drawer--open">' +
    '<div class="t-drawer__header">教学培养</div><span><strong>我的课表</strong></span>' +
    '<span><strong>教务系统</strong></span></div><div class="t-tab-panel"></div>');
  const drawer = document.querySelector('.t-drawer--open');
  drawer.onclick = e => { if (e.target.innerText === '教务系统') taps++; };
  check(advanceGenchPortal(1, page) === 2 && taps === 2, '准确选中教务系统');
  const frame = document.createElement('iframe');
  // srcdoc 优先，离线测试不访问教务站点。
  frame.srcdoc = '<p>示例</p>';
  frame.src = 'https://eams.gench.edu.cn.example.org/';
  document.querySelector('.t-tab-panel').append(frame);
  frame.dispatchEvent(new Event('load'));
  check(advanceGenchPortal(2, page) === 2, '其他站点不触发');
  frame.src = 'https://eams.gench.edu.cn/';
  check(advanceGenchPortal(2, page) === 2, '菜单已点不等于内嵌页面已加载');
  frame.dispatchEvent(new Event('load'));
  frame.hidden = true;
  check(advanceGenchPortal(2, page) === 2, '隐藏页不触发');
  frame.hidden = false;
  check(advanceGenchPortal(2, page) === 3 && taps === 2, '教务页就绪');
  document.body.innerHTML = '<button class="t-button"><svg class="t-icon-view-list"></svg></button>' +
    '<div class="portalLink" style="width:40px;height:40px"></div>'.repeat(3);
  const toggle = document.querySelector('button');
  toggle.onclick = () => taps++;
  check(advanceGenchPortal(0, page) === 4 && taps === 3, '窄屏展开图标菜单');
  check(advanceGenchPortal(4, page) === 4 && taps === 3, '展开动画期间不能再点');
  const courseMenu = document.querySelector('.portalLink');
  courseMenu.textContent = '教学培养';
  courseMenu.onclick = () => taps++;
  check(advanceGenchPortal(4, page) === 1 && taps === 4, '展开后再点教学培养');
  courseMenu.textContent = '';
  document.body.append(toggle.cloneNode(true));
  check(advanceGenchPortal(0, page) === 0 && taps === 4, '多个候选时不猜菜单开关');
  const mobile = new URL('https://my.gench.edu.cn/FAP5.Portal/mobile.html?rnd=123');
  document.body.innerHTML = '<div>我的课表</div><div>教务系统</div><div hidden>常用应用</div>';
  check(!isGenchMobileHome(mobile), '工作台尚未显示');
  document.querySelector('[hidden]').hidden = false;
  check(isGenchMobileHome(mobile) && !isGenchMobileHome(page), '可见手机工作台');
  const heading = '<div><span>通知公告</span><span>22条新通知</span></div>';
  document.body.insertAdjacentHTML('beforeend', heading + '<article>校内公告标题</article>');
  let selected = '';
  document.body.onclick = event => { selected = event.target.innerText; };
  check(!openGenchNotices(page) && !selected, '不操作电脑版');
  document.body.insertAdjacentHTML('beforeend', heading);
  check(!openGenchNotices(mobile) && !selected, '多个候选不猜');
  document.body.lastElementChild.hidden = true;
  check(openGenchNotices(mobile) && selected === '22条新通知', '只打开列表，不点击公告内容');
  check(!isGenchMobileHome(new URL('https://my.gench.edu.cn/FAP5.IdentityServer/SignIn2.html')), '认证页面不是工作台');
}

function runInChrome(page, exercise) {
  const chrome = process.env.CHROME || [
    'C:/Program Files/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/usr/bin/chromium', '/usr/bin/google-chrome',
  ].find(file => fs.existsSync(file)) || 'chromium';
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gench-test-'));
  try {
    const file = path.join(dir, 'test.html');
    const script = '<script>try { (' + exercise + ')(); document.body.textContent="PASS"; }' +
      'catch (error) { document.body.textContent="FAIL: " + error; }</script>';
    fs.writeFileSync(file, page.replace('</body>', () => script + '</body>'));
    const run = spawnSync(chrome, [
      '--headless', '--disable-background-networking', '--disable-extensions', '--no-first-run',
      '--user-data-dir=' + path.join(dir, 'profile'), '--dump-dom', file,
    ], { encoding: 'utf8', timeout: 30000, windowsHide: true });
    assert.ifError(run.error);
    assert.equal(run.status, 0, run.stderr);
    assert.match(run.stdout, /<body>PASS\s*<\/body>/);
  } finally {
    fs.rmSync(dir, {recursive: true, force: true, maxRetries: 4});
  }
}

test('浏览器：粘贴、表格定位、合并单元格、修改开学日、拒绝错位并清空', () => {
  runInChrome(readPage(), exercisePage);
});

test('浏览器：工作台菜单与内嵌教务加载顺序', () => {
  const source = fs.readFileSync(new URL('../tool/gench_portal.js', import.meta.url), 'utf8');
  runInChrome('<!doctype html><meta charset="utf-8"><body><script>' + source + '</script></body>', exercisePortal);
});

function exerciseNotices() {
  const check = (ok, why) => { if (!ok) throw Error(why); };
  const page = new URL('https://my.gench.edu.cn/FAP5.Portal/mobile.html');
  const run = (step, extra = {}, url = page) => noticeStep(url, {step, ...extra});
  const labels = '<div>我的课表</div><div>教务系统</div><div>常用应用</div>';
  const profile = '<div class="me-name">测试同学 0123456</div>';
  const link = '<div><span>通知公告</span><span id="link">2条新通知</span></div>';
  document.body.innerHTML = labels + profile + link;
  let clicks = 0;
  document.querySelector('#link').onclick = () => clicks++;
  check(run('home', {}, new URL('https://my.gench.edu.cn/FAP5.IdentityServer/SignIn2.html')).state === 'wait', '认证页不读取');
  check(run('home', {owner:'1111111'}).state === 'wrong' && !clicks, '不允许账号串用');
  check(run('home', {owner:'0123456'}).state === 'opened' && clicks === 1, '核对学号后只打开列表');
  document.body.innerHTML = labels + link;
  check(run('home', {owner:'0123456'}).state === 'wait', '没有明确学号不读取');
  const row = source => '<div class="t-cell"><div class="t-cell__title-text">测验通知</div><div class="t-cell__description">' + source + '</div></div>';
  document.body.innerHTML = '<div class="t-tabs__item t-tabs__item--active">未读</div><div class="t-tabs__item">已读</div>' +
    '<div class="t-pull-down-refresh">' + row('教务处') + row('图书馆') + '<div class="list-end-text">没有更多了</div></div>';
  const box = document.querySelector('.t-pull-down-refresh');
  box.onclick = () => clicks++;
  const list = run('list');
  check(!list.read && list.items.length === 2 && list.end && clicks === 1, '同步只读列表');
  const target = {title:'测验通知', source:'教务处', date:'', read:false};
  check(run('select', {target:{...target,source:'其他'},read:false}).state === 'missing' && clicks === 1, '部门不符不打开');
  check(run('select', {target,read:false}).state === 'selected' && clicks === 2, '点击精确对应的标题');
  box.insertAdjacentHTML('beforeend', row('教务处'));
  check(run('select', {target,read:false}).state === 'ambiguous' && clicks === 2, '重复项不猜测');
  document.body.insertAdjacentHTML('beforeend', '<div class="message-detail-dialog"><div class="t-dialog message-detail-dialog"><h3>测验通知</h3><span>未读</span>' +
    '<div class="message-detail"><div class="message-content">请按时参加测验<button>标记已读</button></div><div class="message-content"><a>第二段</a></div></div><button class="t-button">标记已读</button></div></div>');
  document.querySelector('.message-detail-dialog').onclick = () => clicks++;
  check(run('detail',{target}).body.endsWith('第二段') && clicks === 2, '只提取正文，不自动操作');
  check(run('mark',{target:{...target,title:'另一个'}}).state === 'wait' && clicks === 2, '错误弹窗不确认');
  check(run('mark',{target}).state === 'marked' && clicks === 3, '仅点击详情外的已读按钮');
  check(run('mark',{target:{...target,read:true}}).state === 'wait' && clicks === 3, '已读不重复操作');
  document.querySelector('.message-detail-dialog span').textContent = '已读';
  check(run('detail',{target}).read, '可见标记已读才确认');
}

test('浏览器：公告按工作台可见学号核验，列表不触发已读，单条精确匹配', () => {
  const source = ['gench_portal', 'gench_notices'].map(file => fs.readFileSync(new URL('../tool/' + file + '.js', import.meta.url), 'utf8')).join('\n');
  runInChrome('<!doctype html><meta charset="utf-8"><body><script>' + source + '</script></body>', exerciseNotices);
});

function exerciseGrades() {
  const check = (ok, name) => { if (!ok) throw Error(name); };
  const term = n => '<div><div><h3 class="semesterName">2024-2025-' + n + '</h3></div>' +
    '<table class="student-grade-table"><thead><tr><td>课程名称</td><td>学分</td><td>绩点</td><td>成绩</td><td>成绩明细</td></tr></thead>' +
    '<tbody><tr><td><div class="course-name">测试课</div><div>A012&nbsp; | 基础 | 学科 | 必修</div></td>' +
    '<td>3</td><td>--</td><td>82</td><td><span class="subGradeProcess">X1:80</span>' +
    '<span class="subGradeProcess">期末:84</span></td></tr></tbody></table></div>';
  document.body.innerHTML = '<aside>无关姓名和学号</aside><div class="selectize-input">...</div>' +
    '<span>总平均绩点:3.20</span><div class="table-wrapper">' + term(2) + term(1) +
    '<div hidden><table class="student-grade-table"></table></div></div>';
  const read = () => readGenchGrades(document);
  const payload = read();
  const {gpa, terms} = JSON.parse(payload);
  check(!payload.includes('无关') && gpa === '3.20', '仅提取成绩字段');
  check(terms.length === 2 && terms[1].name === '2024-2025-1', '保留学期且不读取模板');
  const row = terms[0].rows[0];
  check(row.name === '测试课' && row.score === '82' && row.point === '--' && row.credit === '3', '成绩列');
  check(row.details.join('|') === 'X1:80|期末:84', '保留明细边界');
  const filter = document.querySelector('.selectize-input');
  filter.textContent = '2024-2025-1';
  check(!read(), '不接受筛选后的单学期快照');
  filter.textContent = '...';
  const cell = document.querySelector('thead td');
  cell.innerText = '课程编号';
  check(!read(), '表头异常整份拒绝');
  cell.innerText = '课程名称';
  document.querySelector('tbody').innerHTML = '';
  check(!read(), '未加载完不交回');
}

test('浏览器：建桥成绩只读取完整的多学期成绩单', () => {
  const source = fs.readFileSync(new URL('../tool/gench_grades.js', import.meta.url), 'utf8');
  runInChrome('<!doctype html><meta charset="utf-8"><body><script>' + source + '</script></body>', exerciseGrades);
});
