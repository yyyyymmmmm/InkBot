const $ = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const root = document.documentElement;
const screens = ['sessions', 'bots', 'jobs', 'artifacts'];
const labels = ['会话', '智能体', '任务', '资料库'];
const source = i => 'assets/' + screens[i] + '-' + root.dataset.theme + '.webp';
const menu = $('.menu');
const hero = $('#hero-shot');
const feature = $('.detail img');
const zoom = $('#zoom');
zoom.onclick = e => { if (e.target === zoom) zoom.close(); };
const controls = all('.feature-list button');
const hotspots = all('.hotspots button');
let current = 0;
let selected = 0;
let enlarged = 0;

function setMenu(open) {
  $('header').classList.toggle('open', open);
  menu.setAttribute('aria-expanded', open);
  menu.setAttribute('aria-label', open ? '收起导航' : '展开导航');
  $('.menu use').setAttribute('href', open ? '#close' : '#lines');
}
menu.onclick = () => setMenu(menu.getAttribute('aria-expanded') !== 'true');
document.addEventListener('click', e => { if (!menu.contains(e.target)) setMenu(false); });
document.addEventListener('focusin', e => { if (!e.target.closest('header')) setMenu(false); });
document.addEventListener('keydown', e => {
  if (e.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') {
    setMenu(false);
    menu.focus();
  }
  if (!zoom.open) return;
  if (e.key === 'ArrowLeft') showZoom(enlarged - 1);
  if (e.key === 'ArrowRight') showZoom(enlarged + 1);
});
const links = all('nav a');
function highlightNav() {
  $('header').classList.toggle('sticky', scrollY > 16);
  const atEnd = scrollY + innerHeight >= root.scrollHeight - 3;
  const active = atEnd ? links.at(-1) : links.filter(a => $(a.hash).getBoundingClientRect().top <= 125).pop();
  links.forEach(a => {
    if (a === active) a.setAttribute('aria-current', 'location');
    else a.removeAttribute('aria-current');
  });
}
window.addEventListener('scroll', highlightNav, { passive: true });
window.addEventListener('resize', highlightNav);
highlightNav();

function preview(img, i) {
  img.src = source(i);
  img.alt = 'InkBot ' + labels[i] + '界面，使用演示数据';
  img.parentElement.setAttribute('aria-label', '放大查看' + labels[i] + '截图');
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches && document.readyState === 'complete') {
    img.animate([{ opacity: .6 }, { opacity: 1 }], { duration: 210 });
  }
}
const dots = labels.map((name, i) => {
  const b = document.createElement('button');
  b.setAttribute('aria-label', name);
  b.title = name;
  b.onclick = hotspots[i].onclick = () => showPage(i);
  $('.pager').append(b);
  return b;
});
function showPage(i) {
  current = (i + labels.length) % labels.length;
  preview(hero, current);
  for (const group of [hotspots, dots]) {
    group.forEach((b, n) => b.setAttribute('aria-pressed', n === current));
  }
}
function selectFeature(i) {
  selected = i;
  controls.forEach((b, n) => {
    b.setAttribute('aria-expanded', n === i);
    document.getElementById(b.getAttribute('aria-controls')).hidden = n !== i;
  });
  preview(feature, i);
}
controls.forEach((b, i) => b.onclick = () => selectFeature(i));
function showZoom(i) {
  enlarged = (i + labels.length) % labels.length;
  $('#zoom img').src = source(enlarged);
  $('#zoom img').alt = labels[enlarged] + '页面，模拟器演示数据';
  $('#zoom span').textContent = labels[enlarged] + ' · ' + (enlarged + 1) + ' / 4';
  if (!zoom.open) zoom.showModal();
}
$('.inspect').onclick = () => showZoom(current);
$('.detail').onclick = () => showZoom(selected);
$('.prev').onclick = () => showZoom(enlarged - 1);
$('.next').onclick = () => showZoom(enlarged + 1);
function swipe(el, fn) {
  let x, y;
  el.addEventListener('touchstart', e => {
    x = e.touches[0].clientX;
    y = e.touches[0].clientY;
  }, { passive: true });
  el.addEventListener('touchend', e => {
    const dx = e.changedTouches[0].clientX - x;
    if (Math.abs(dx) > 48 && Math.abs(dx) > Math.abs(e.changedTouches[0].clientY - y) * 1.5) fn(-Math.sign(dx));
  });
}
swipe($('.glass'), delta => showPage(current + delta));
swipe($('#zoom img'), delta => showZoom(enlarged + delta));

function theme(mode) {
  root.dataset.theme = mode;
  $('.theme').setAttribute('aria-label', mode === 'light' ? '切换深色模式' : '切换浅色模式');
  $('meta[name="theme-color"]').content = mode === 'light' ? '#faf9f3' : '#0e241e';
  showPage(current);
  selectFeature(selected);
}
$('.theme').onclick = () => {
  theme(root.dataset.theme === 'light' ? 'dark' : 'light');
  try { localStorage.setItem('inkbot-theme', root.dataset.theme); } catch {}
};
theme(root.dataset.theme);

const choices = all('.choice button');
choices.forEach(button => button.onclick = () => {
  choices.forEach(b => {
    b.setAttribute('aria-pressed', b === button);
    document.getElementById(b.getAttribute('aria-controls')).hidden = b !== button;
  });
});
all('[data-open]').forEach(button => button.onclick = () => {
  button.closest('dialog')?.close();
  document.getElementById(button.dataset.open).showModal();
});
all('dialog').forEach(dialog => {
  dialog.querySelector('.close').onclick = () => dialog.close();
  dialog.addEventListener('click', e => {
    if (e.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    if (e.clientX < rect.left || e.clientX > rect.right || e.clientY < rect.top || e.clientY > rect.bottom) dialog.close();
  });
});
$('#start a').onclick = () => $('#start').close();
$('.copy').onclick = async () => {
  try {
    await navigator.clipboard.writeText($('code').textContent);
    $('.copy').textContent = '已复制';
  } catch {
    const range = document.createRange();
    range.selectNodeContents($('code'));
    window.getSelection().removeAllRanges();
    window.getSelection().addRange(range);
    $('.copy').textContent = '已选中，请手动复制';
  }
};
$('#start').onclose = () => {
  $('.copy').textContent = '复制命令';
  $('#start details').open = false;
};
const run = $('.run');
const list = $('.checklist');
let timer;
function progress() {
  $('.checklist h3 span').textContent = all('.checklist :checked').length + ' / 3';
}
function resetDemo() {
  clearTimeout(timer);
  list.hidden = true;
  all('.checklist input').forEach(box => box.checked = false);
  run.disabled = false;
  run.textContent = '整理成待办';
}
list.onchange = progress;
run.onclick = () => {
  if (!list.hidden) return resetDemo();
  run.textContent = '正在整理…';
  run.disabled = true;
  timer = setTimeout(() => {
    list.hidden = false;
    progress();
    run.disabled = false;
    run.textContent = '重置示例';
    list.querySelector('input').focus();
  }, 550);
};
$('#demo').onclose = resetDemo;
