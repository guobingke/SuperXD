// 各版手机工作台文件名不同，只认已渲染的首页菜单，不读取表单。
function isGenchMobileHome(page) {
  if (page.origin !== 'https://my.gench.edu.cn' || !/^\/FAP5\.Portal\/[^/]+\.html$/.test(page.pathname) ||
      page.pathname === '/FAP5.Portal/pc2.html') return false;
  const labels = new Set(document.body.innerText.split(/\s+/));
  return ['我的课表', '教务系统', '常用应用'].every(label => labels.has(label));
}

// 仅定位可见的「通知公告」列表入口。标题和计数要在同一个小标题栏中，绝不打开某条公告。
function openGenchNotices(page) {
  if (!isGenchMobileHome(page)) return false;
  const candidates = [...document.querySelectorAll('span,div,a,strong,h2,h3,button,b,p,i,em,label,small')]
    .filter(el => el.offsetWidth && el.offsetHeight && getComputedStyle(el).visibility === 'visible' &&
      /^(?:\d+条新通知|更多)$/.test(el.innerText.replace(/\s/g, '')))
    .filter(el => ![...el.children].some(child => child.innerText?.trim() === el.innerText.trim()))
    .filter(el => {
      for (let parent = el.parentElement, i = 0; parent && i < 3; i++, parent = parent.parentElement) {
        if (/^通知公告(?:\d+条新通知|更多)[›>»]?$/.test(parent.innerText.replace(/\s/g, ''))) return true;
      }
      return false;
    });
  if (candidates.length !== 1) return false;
  candidates[0].click();
  return true;
}

// 0 等待教学培养，1 等待抽屉，2 等待教务框架，3 可以打开课表，4 等待侧栏展开。
// 只操作工作台上可见的两个入口，不进入 iframe 或读取登录表单。
function advanceGenchPortal(step, page) {
  if (page.origin !== 'https://my.gench.edu.cn' || page.pathname !== '/FAP5.Portal/pc2.html') return -1;
  const visible = el => el.offsetWidth > 0 && el.offsetHeight > 0 &&
    getComputedStyle(el).visibility === 'visible';
  const unique = (root, selector, label) => {
    const matches = [...root.querySelectorAll(selector)]
      .filter(el => visible(el) && el.innerText.trim() === label);
    return matches.length === 1 ? matches[0] : null;
  };
  const frameSelector = '.t-tab-panel iframe[src^="https://eams.gench.edu.cn/"]';
  if (step === 2) {
    const ready = [...document.querySelectorAll(frameSelector)]
      .some(el => visible(el) && el.hasAttribute('data-superxd-loaded'));
    return ready ? 3 : 2;
  }

  const header = unique(document, '.t-drawer--open .t-drawer__header', '教学培养');
  if (!header) {
    if ((step !== 0 && step !== 4) || [...document.querySelectorAll('.t-drawer--open')].some(visible)) return step;
    const menu = unique(document, '.portalLink', '教学培养');
    if (!menu) {
      const links = [...document.querySelectorAll('.portalLink')].filter(visible);
      const toggles = [...document.querySelectorAll('button.t-button .t-icon-view-list')]
        .map(icon => icon.closest('button')).filter(visible);
      if (step === 0 && toggles.length === 1 && links.length > 1 &&
          links.every(el => el.offsetWidth <= 64 && !el.innerText.trim())) {
        toggles[0].click();
        return 4;
      }
      return step;
    }
    if (menu.classList.contains('portalLinkSelected')) return step;
    menu.click();
    return 1;
  }
  const entry = unique(header.closest('.t-drawer--open'), 'strong', '教务系统');
  if (!entry) return 1;

  // 在点击前监听，避免错过异步插入的 iframe；不将 load 当作登录成功。
  const mark = event => {
    if (event.target instanceof HTMLIFrameElement && event.target.matches(frameSelector)) {
      event.target.setAttribute('data-superxd-loaded', '');
    }
  };
  document.addEventListener('load', mark, true);
  setTimeout(() => document.removeEventListener('load', mark, true), 25000);
  entry.click();
  return 2;
}
