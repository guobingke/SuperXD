// 只操作手机工作台正常展示的控件。只返回纯文本，不获取登录表单、链接或网页存储。
function noticeStep(page, request) {
  const wait = {state: 'wait'};
  if (page.origin !== 'https://my.gench.edu.cn' ||
      !/^\/FAP5\.Portal\/[^/]+\.html$/.test(page.pathname) ||
      page.pathname === '/FAP5.Portal/pc2.html') return wait;

  const visible = el => el.offsetWidth && el.offsetHeight &&
    getComputedStyle(el).visibility === 'visible';
  const all = (selector, root = document) => [...root.querySelectorAll(selector)].filter(visible);
  const label = node => (node?.innerText || '').replace(/\s+/g, ' ').trim();
  const {step, target, read, owner} = request;
  if (step === 'home') {
    if (!isGenchMobileHome(page)) return wait;
    const names = all('.me-name');
    const id = names.length === 1 && label(names[0]).match(/(?:^|\D)(\d{6,16})$/);
    if (!id) return wait;
    if (id[1] !== owner) return {state:'wrong'};
    const count = document.body.innerText.match(/(\d+)\s*条新通知/);
    if (!openGenchNotices(page)) return wait;
    return {state:'opened', count:count ? Number(count[1]) : null};
  }

  const dialogs = all('.t-dialog.message-detail-dialog');
  if (step === 'detail' || step === 'mark') {
    if (!target || dialogs.length !== 1) return wait;
    const dialog = dialogs[0];
    const articles = all('.message-detail', dialog);
    if (articles.length !== 1) return wait;
    const body = all('.message-content', articles[0]);
    if (!body.length) return wait;
    // 校方文章内的同名按钮或文字绝不作为系统操作入口。
    const header = all('div,span,h1,h2,h3,h4,b,strong,p', dialog)
      .filter(n => !n.closest('.message-content,button,.t-button') && !body.some(node => n.contains(node)));
    const titleMatches = n => label(n) === target.title || [...n.childNodes].some(
      node => node.nodeType === 3 && node.textContent.replace(/\s+/g,' ').trim() === target.title);
    if (!header.some(titleMatches)) return wait;
    const confirmed = header.some(n => label(n) === '已读');
    const content = body.map(n => n.innerText.trim()).filter(Boolean).join('\n\n');
    if (!content || content.length > 65536) return wait;
    if (step === 'detail') return {state:'detail', body:content, read:confirmed};
    if (confirmed || target.read) return wait;
    const mark = all('button,.t-button', dialog).filter(n =>
      !n.closest('.message-content') && !n.disabled &&
      /^(标记已读|标为已读|标记为已读|设为已读|已读|我已读)$/.test(label(n)));
    if (mark.length !== 1) return wait;
    mark[0].click();
    return {state:'marked'};
  }
  if (dialogs.length) return wait;
  const tabs = all('.t-tabs__item').filter(el => ['未读','已读'].includes(label(el)));
  const active = tabs.filter(el => el.classList.contains('t-tabs__item--active'));
  if (tabs.length !== 2 || active.length !== 1) return wait;
  const current = label(active[0]) === '已读';
  if (step === 'tab') {
    const tab = tabs.filter(n => label(n) === (read ? '已读' : '未读'));
    if (tab.length !== 1) return wait;
    if (read !== current) tab[0].click();
    return {state:'tab'};
  }
  if (read !== undefined && read !== current) return wait;
  const areas = all('.t-pull-down-refresh');
  if (areas.length !== 1) return wait;
  const area = areas[0];
  const rows = all('.t-cell', area).map(cell => {
    const element = cell.querySelector('.t-cell__title-text');
    const title = label(element);
    const source = label(cell.querySelector('.t-cell__description'));
    const date = label(cell.querySelector('time,.t-cell__note')).match(/^20\d\d-\d\d-\d\d/)?.[0] || '';
    return {element, item:{title, source, date}};
  }).filter(row => row.item.title && visible(row.element));
  if (step === 'select' && target && read === current) {
    const matches = rows.filter(({item}) => item.title === target.title &&
      item.source === target.source && item.date === target.date);
    if (matches.length !== 1) return {state:matches.length ? 'ambiguous' : 'missing'};
    matches[0].element.scrollIntoView({block:'center'});
    matches[0].element.click();
    return {state:'selected'};
  }
  if (step === 'more') {
    area.scrollTop = area.scrollHeight;
    return {state:'more'};
  }
  if (step !== 'list') return wait;
  const end = !!all('.list-end-text', area).length ||
    (!rows.length && /暂无(消息|通知|数据|内容|公告)|没有更多/.test(label(area)));
  if (!rows.length && !end) return wait;
  return {state:'list', read:current, end, items:rows.slice(0,100).map(row => row.item)};
}
