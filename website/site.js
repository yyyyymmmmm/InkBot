const $ = selector => document.querySelector(selector);
const all = selector => [...document.querySelectorAll(selector)];
const root = document.documentElement;
const screens = ['sessions', 'bots', 'jobs', 'artifacts'];
const labels = ['会话', '智能体', '任务', '资料库'];
const source = i => 'assets/' + screens[i] + '-' + root.dataset.theme + '.webp';
const menu = $('.menu');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const feature = $('.detail img');
const zoom = $('#zoom');
const controls = all('.switcher button');
const stories = all('.story article');
let selected = 0;
let enlarged = 0;

function setMenu(open) {
  $('header').classList.toggle('open', open);
  menu.setAttribute('aria-expanded', open);
  menu.setAttribute('aria-label', open ? '收起导航' : '展开导航');
  $('.menu use').setAttribute('href', open ? '#close' : '#lines');
}
menu.onclick = e => {
  const open = menu.getAttribute('aria-expanded') !== 'true';
  setMenu(open);
  // The mobile menu follows its trigger visually, but precedes it in the desktop tab order.
  if (open && e.detail === 0) links[0].focus({preventScroll:true});
};
document.addEventListener('click', e => { if (!menu.contains(e.target)) setMenu(false); });
document.addEventListener('focusin', e => {
  if (!e.target.closest('#nav, .menu') && menu.getAttribute('aria-expanded') === 'true') setMenu(false);
});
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
window.addEventListener('resize', () => {
  if (menu.getAttribute('aria-expanded') === 'true' && !menu.getClientRects().length) setMenu(false);
  highlightNav();
});
highlightNav();

function preview(img, i) {
  img.src = source(i);
  img.alt = 'InkBot ' + labels[i] + '界面，使用演示数据';
  img.closest('button').setAttribute('aria-label', '放大查看' + labels[i] + '截图');
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches && document.readyState === 'complete') {
    img.animate([{ opacity: .6 }, { opacity: 1 }], { duration: 210 });
  }
}
function selectFeature(i) {
  selected = (i + labels.length) % labels.length;
  controls.forEach((b, n) => {
    b.setAttribute('aria-pressed', n === selected);
    stories[n].hidden = n !== selected;
  });
  $('.try-files').hidden = selected !== 3;
  preview(feature, selected);
}
controls.forEach((b, i) => b.onclick = () => {
  if (i !== selected) selectFeature(i);
});
all('.side').forEach(b => b.onclick = () => showZoom(Number(b.dataset.page)));
function showZoom(i) {
  enlarged = (i + labels.length) % labels.length;
  $('#zoom img').src = source(enlarged);
  $('#zoom img').alt = labels[enlarged] + '页面，模拟器演示数据';
  $('#zoom span').textContent = labels[enlarged] + ' · ' + (enlarged + 1) + ' / 4';
  if (!zoom.open) zoom.showModal();
}
$('.inspect').onclick = () => showZoom(selected);
$('.detail').onclick = () => showZoom(selected);
$('.prev').onclick = () => showZoom(enlarged - 1);
$('.next').onclick = () => showZoom(enlarged + 1);
function swipe(el, fn) {
  let x, y;
  el.addEventListener('touchstart', e => {
    if (e.touches.length !== 1) { x = undefined; return; }
    x = e.touches[0].clientX;
    y = e.touches[0].clientY;
  }, { passive: true });
  el.addEventListener('touchend', e => {
    if (x === undefined || e.touches.length) return;
    const dx = e.changedTouches[0].clientX - x;
    x = undefined;
    if (Math.abs(dx) > 48 && Math.abs(dx) > Math.abs(e.changedTouches[0].clientY - y) * 1.5) fn(-Math.sign(dx));
  });
}
swipe($('.exhibit'), delta => selectFeature(selected + delta));
swipe($('#zoom img'), delta => showZoom(enlarged + delta));

function theme(mode) {
  root.dataset.theme = mode;
  $('.theme').setAttribute('aria-label', mode === 'light' ? '切换深色模式' : '切换浅色模式');
  $('meta[name="theme-color"]').content = mode === 'light' ? '#d8f8ee' : '#001e26';
  all('.side').forEach(b => preview(b.querySelector('img'), Number(b.dataset.page)));
  all('.brand img, #start img').forEach(img => img.src = mode === 'dark' ? 'assets/night-icon.png' : 'assets/chat-wing.png');
  chooseColor(colorIndex);
  selectFeature(selected);
}
$('.theme').onclick = () => {
  theme(root.dataset.theme === 'light' ? 'dark' : 'light');
  try { localStorage.setItem('inkbot-theme', root.dataset.theme); } catch {}
};


const choices = all('.choice button');
choices.forEach(button => button.onclick = () => {
  choices.forEach(b => {
    b.setAttribute('aria-pressed', b === button);
    document.getElementById(b.getAttribute('aria-controls')).hidden = b !== button;
  });
});
all('[data-open]').forEach(button => button.onclick = () => {
  const destination = document.getElementById(button.dataset.open);
  if (destination.open) return;
  // Keep the invoking dialog in the native stack. Closing the example then
  // restores the exact button, expanded guide and scroll position.
  if (destination.id === 'demo') setMode(button.matches('.try-files') ? 1 : 0);
  destination.showModal();
});
all('dialog').forEach(dialog => {
  dialog.querySelector('.close').onclick = () => dialog.close();
  dialog.addEventListener('click', e => {
    if (e.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    if (dialog === zoom || e.clientX < rect.left || e.clientX > rect.right || e.clientY < rect.top || e.clientY > rect.bottom) dialog.close();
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
  $('.run span').textContent = '整理成待办';
}
list.onchange = progress;
run.onclick = () => {
  if (!list.hidden) return resetDemo();
  $('.run span').textContent = '正在整理…';
  run.disabled = true;
  if (!reduced.matches) {
    $('.run svg').animate([
      {transform:'translate(0,0) rotate(0deg)'},
      {transform:'translate(24px,-49px) rotate(-18deg)',offset:.55},
      {transform:'translate(30px,-152px) rotate(-38deg) scale(.65)',opacity:0}
    ],{duration:540,easing:'cubic-bezier(.32,.04,.24,1)'});
  }
  timer = setTimeout(() => {
    list.hidden = false;
    progress();
    run.disabled = false;
    $('.run span').textContent = '重置示例';
    if (!$('#meeting').hidden && [run, document.body].includes(document.activeElement)) list.querySelector('input').focus();
  }, 550);
};


// Ordered like AppIconChoice.all and SkinCatalog.inkBotThemes.
const icons = [
  ["Default", "对话"],
  ["InkDot", "墨点"],
  ["WingBot", "翼仔"],
  ["Glow", "流光"],
  ["InkSwift", "墨燕"],
  ["StarMatrix", "星阵"],
  ["PixelBird", "像素雀"],
  ["PaperKite", "纸鸢"],
  ["FeatherTrail", "羽迹"],
  ["BlueSwift", "蓝色飞鸟"],
  ["PenNib", "笔尖"],
  ["Tides", "潮汐"],
  ["Letter", "信封"],
  ["Orbit", "轨道"],
  ["NightFlight", "夜航"]
];
const themes = [
  ["松烟绿", "F5F6F0 E8EDE5 293833 D6ECE1 006D5B FDFEF9 006D5B", "141F1D 263631 D7E3DD 20463C 6DD7B7 202E2A 6DD7B7"],
  ["iOS", "FFFFFF F2F2F7 19191C E9E9EE 005AC8 F5F5F7 004DBE", "000000 1C1C1E F5F5F7 303034 70B6FF 1C1C1E 70B6FF"],
  ["Notion", "FFFFFF F7F6F3 37352F EFEDE9 37352F F7F6F3 195FA0", "191919 111110 E7E6E3 30302D E7E6E3 242422 83BFFF"],
  ["GitHub", "FFFFFF F6F8FA 1F2328 E6EDF3 1A7338 F6F8FA 0969DA", "0D1117 06090E E6EDF3 1E2936 62C788 161B22 75B6FF"],
  ["Codex", "FFFFFF F5F5F6 0D0D0D F1F1F2 0D0D0D F8F8F8 0061B8", "181818 101010 F8F8F8 303030 F8F8F8 232323 64B5FF"],
  ["Claude", "FAF9F5 EFEDE6 282621 F2E5DB A34428 F1EFE7 9C4329", "1C1B19 11110F F5F1E9 3A2E27 F39D7C 292723 F39D7C"],
  ["VS Code", "FFFFFF F8F8F8 3B3B3B E4EDF5 005FB8 F5F6F8 005FB8", "1F1F1F 181818 DCDCDC 303841 76BFFF 292929 76BFFF"],
  ["DeepSeek", "FFFFFF F4F6FC 20232A EAF0FF 4057D4 F5F6F9 374FC8", "25262B 191A1F EDEEF4 323D5A 9CAFFF 303136 9CAFFF"],
  ["纸张", "FFFCF0 F2F0E5 25231F E6EEE6 146963 F3F0E4 146963", "191817 100F0F F2F0E5 253B37 69C9BA 282623 69C9BA"]
];
let colorIndex = 0;
function option(selector, name, action) {
  const b = document.createElement('button');
  b.title = name;
  b.setAttribute('aria-label', name);
  b.onclick = action;
  $(selector).append(b);
  return b;
}
const swatches = themes.map(([name], i) => option('.swatches', name, () => chooseColor(i)));
function chooseColor(i) {
  colorIndex = i;
  const mode = root.dataset.theme === 'dark' ? 2 : 1;
  swatches.forEach((b, n) => {
    b.setAttribute('aria-pressed', i === n);
    const [, , , mine, action] = themes[n][mode].split(' ');
    b.style.setProperty('--swatch', 'linear-gradient(130deg,#' + mine + ' 50%,#' + action + ' 51%)');
  });
  const sample = $('.sample');
  const values = themes[i][mode].split(' ');
  ['base','panel','text','mine','send','reply'].forEach((key,j) => sample.style.setProperty('--'+key, '#'+values[j]));
  $('#palette-name').textContent = themes[i][0];
}
let iconIndex = 0;
const tiles = icons.map(([asset,name], i) => {
  const b = option('.fan', name, () => chooseIcon(i));
  const img = new Image();
  img.alt = '';
  img.src = 'assets/icons/' + asset + '.webp';
  b.append(img);
  return b;
});
function chooseIcon(index) {
  const count = icons.length;
  iconIndex = (index + count) % count;
  tiles.forEach((b, i) => {
    const k = (i - iconIndex + count + 7) % count - 7;
    b.style.setProperty('--k', k);
    b.style.setProperty('--depth', Math.abs(k));
    b.style.zIndex = 8 - Math.abs(k);
    b.setAttribute('aria-pressed', k === 0);
    b.inert = Math.abs(k) > 2;
    b.tabIndex = k === 0 ? 0 : -1;
  });
  $('#icon-name').textContent = icons[iconIndex][1];
  $('#icon-no').textContent = String(iconIndex + 1).padStart(2,'0') + ' / ' + count;
}
$('.back').onclick = () => chooseIcon(iconIndex - 1);
$('.forward').onclick = () => chooseIcon(iconIndex + 1);
$('.fan').onkeydown = e => {
  if (!['ArrowLeft','ArrowRight'].includes(e.key)) return;
  chooseIcon(iconIndex + (e.key === 'ArrowLeft' ? -1 : 1));
  tiles[iconIndex].focus({preventScroll:true});
};
swipe($('.fan'), delta => chooseIcon(iconIndex + delta));
chooseIcon(0);
theme(root.dataset.theme);

const modes = all('.modes button');
function setMode(i) {
  modes.forEach((b,n) => b.setAttribute('aria-pressed',i === n));
  $('#meeting').hidden = i !== 0;
  $('#files').hidden = i !== 1;
}
modes.forEach((b,i) => b.onclick = () => setMode(i));
const form = $('#files form');
const request = $('#files input[type=text]');
const selection = () => all('#files input:checked').map(input => input.value);
form.oninput = () => {
  $('.review').disabled = selection().length < 2 || !request.value.trim();
};
function draft(active) {
  form.hidden = active;
  $('.draft').hidden = !active;
}
form.onsubmit = e => {
  e.preventDefault();
  if ($('.review').disabled) return;
  $('.draft h3').textContent = $('#files select').value + ' · 聊天草稿';
  $('.draft p').textContent = selection().join('  +  ');
  $('.draft blockquote').textContent = request.value;
  draft(true);
  $('.draft h3').focus();
};
$('.revise').onclick = () => {
  draft(false);
  request.focus();
};
$('#demo').onclose = () => {
  resetDemo();
  form.reset();
  form.oninput();
  draft(false);
};

// The two side devices open slightly as the illustration scrolls away.
const stage = $('.stage');
function pose() {
  if (reduced.matches || scrollY > innerHeight * 1.6) return;
  stage.style.setProperty('--progress', Math.min(1,scrollY / (innerHeight * .65)));
}
window.addEventListener('scroll', pose, { passive:true });
pose();
