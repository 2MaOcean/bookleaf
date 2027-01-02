(function () {
  'use strict';

  /* ============ 工具 ============ */

  var ICONS = (typeof this.BOOKLEAF_ICONS === 'object' && this.BOOKLEAF_ICONS) || {};
  function icon(name, size) {
    return '<svg viewBox="0 -960 960 960" width="' + (size || 22) + '" height="' + (size || 22) +
      '" aria-hidden="true"><path d="' + String(ICONS[name] || '') + '"/></svg>';
  }
  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text != null) node.textContent = text;
    return node;
  }
  function escapeHtml(value) {
    return String(value).replace(/[&<>"']/g, function (ch) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch];
    });
  }
  function clamp(v, min, max) { return Math.min(max, Math.max(min, v)); }
  function formatFileSize(bytes) {
    if (!(bytes > 0)) return '0 B';
    if (bytes < 1024) return bytes + ' B';
    var kb = bytes / 1024;
    if (kb < 1024) return kb.toFixed(kb < 10 ? 1 : 0) + ' KB';
    var mb = kb / 1024;
    if (mb < 1024) return mb.toFixed(mb < 10 ? 1 : 0) + ' MB';
    return (mb / 1024).toFixed(2) + ' GB';
  }

  /* ============ 数据 ============ */

  var books = [];
  (function parseBooks() {
    var holder = document.getElementById('bookleaf-books');
    if (!holder) return;
    try {
      var raw = JSON.parse(holder.textContent || '[]');
      if (Array.isArray(raw)) {
        books = raw.filter(function (b) { return b && typeof b.title === 'string'; });
        // 旧版分享文件没有 id，本机进度按标题和文件名区分书本。
        books.forEach(function (book) {
          if (!book.id) book.id = 'legacy:' + book.title + '|' + (book.fileName || '');
        });
      }
    } catch (e) { books = []; }
  })();

  var STORE_KEY = 'bookleaf-share-ui.v1';
  var DEFAULT_SEED = '5b6b4a';
  var settings = {
    theme: '',
    fontSize: 17,
    lineHeight: 1.75,
    seedColor: DEFAULT_SEED,
    readerPaper: 'paper',
    readerTypeface: 'system',
    invertImages: false,
    offsets: {},
    bookmarks: {},
    progress: {}
  };

  function seedKey(value) {
    if (typeof value === 'number') {
      var hex = (value >>> 0).toString(16);
      while (hex.length < 8) hex = '0' + hex;
      return hex.slice(2);
    }
    if (typeof value === 'string') {
      var text = value.replace('#', '').toLowerCase();
      if (text.length === 8) text = text.slice(2);
      return text || DEFAULT_SEED;
    }
    return DEFAULT_SEED;
  }
  function validPaper(value) {
    return value === 'paper' || value === 'warm' || value === 'white' || value === 'night';
  }
  function validTypeface(value) {
    return value === 'system' || value === 'serif' || value === 'sans';
  }
  /// 分享文件里带的阅读外观作为初始值；本机改过的设置优先。
  (function loadSettings() {
    var holder = document.getElementById('bookleaf-prefs');
    if (holder) {
      try {
        var embedded = JSON.parse(holder.textContent || 'null');
        if (embedded && typeof embedded === 'object') {
          if (embedded.themeMode === 'light' || embedded.themeMode === 'dark') {
            settings.theme = embedded.themeMode;
          }
          if (typeof embedded.textFontSize === 'number') {
            settings.fontSize = clamp(embedded.textFontSize, 13, 28);
          }
          if (typeof embedded.readerLineHeight === 'number') {
            settings.lineHeight = clamp(embedded.readerLineHeight, 1.3, 2.4);
          }
          if (embedded.seedColor !== undefined) settings.seedColor = seedKey(embedded.seedColor);
          if (validPaper(embedded.readerPaper)) settings.readerPaper = embedded.readerPaper;
          if (validTypeface(embedded.readerTypeface)) settings.readerTypeface = embedded.readerTypeface;
          if (typeof embedded.invertImages === 'boolean') settings.invertImages = embedded.invertImages;
        }
      } catch (e) { /* 忽略损坏的内嵌设置 */ }
    }
    try {
      var raw = localStorage.getItem(STORE_KEY);
      if (!raw) return;
      var parsed = JSON.parse(raw);
      if (parsed && typeof parsed === 'object') {
        if (parsed.theme === 'light' || parsed.theme === 'dark' || parsed.theme === '') settings.theme = parsed.theme;
        if (typeof parsed.fontSize === 'number') settings.fontSize = clamp(parsed.fontSize, 13, 28);
        if (typeof parsed.lineHeight === 'number') settings.lineHeight = clamp(parsed.lineHeight, 1.3, 2.4);
        if (typeof parsed.seedColor === 'string') settings.seedColor = parsed.seedColor;
        if (validPaper(parsed.readerPaper)) settings.readerPaper = parsed.readerPaper;
        if (validTypeface(parsed.readerTypeface)) settings.readerTypeface = parsed.readerTypeface;
        if (typeof parsed.invertImages === 'boolean') settings.invertImages = parsed.invertImages;
        if (parsed.offsets && typeof parsed.offsets === 'object') settings.offsets = parsed.offsets;
        if (parsed.bookmarks && typeof parsed.bookmarks === 'object') settings.bookmarks = parsed.bookmarks;
        if (parsed.progress && typeof parsed.progress === 'object') settings.progress = parsed.progress;
      }
    } catch (e) { /* 忽略损坏的本地设置 */ }
  })();
  function saveSettings() {
    try { localStorage.setItem(STORE_KEY, JSON.stringify(settings)); } catch (e) { /* 隐私模式下忽略 */ }
  }

  /* ============ 主题与阅读外观 ============ */

  function appIsDark() {
    if (settings.theme === 'dark') return true;
    if (settings.theme === 'light') return false;
    return window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
  }
  function paletteFor(dark) {
    var all = window.BOOKLEAF_PALETTES || {};
    var group = all[settings.seedColor] || all[DEFAULT_SEED] || {};
    return group[dark ? 'dark' : 'light'] || {};
  }
  /// 按 App 的 ReaderPalette 计算阅读底色、正文色和次要文字色。
  function readerPaperColors(paper) {
    var dark = appIsDark();
    var palette = paletteFor(dark);
    switch (paper) {
      case 'warm':
        return {
          background: dark ? '#1e1a13' : '#f3e7cc',
          foreground: dark ? '#e8e1d2' : '#2a2519',
          muted: dark ? '#b2a993' : '#6b6350',
          dark: dark
        };
      case 'white':
        return {
          background: dark ? '#101210' : '#ffffff',
          foreground: dark ? '#e2e3d9' : '#1a1d16',
          muted: dark ? '#b8bcae' : '#5a5f52',
          dark: dark
        };
      case 'night':
        return {
          background: '#0a0b09',
          foreground: '#d6d8cd',
          muted: '#8e9285',
          dark: true
        };
      default:
        return {
          background: dark ? '#0e1012' : '#e7e2d7',
          foreground: palette.onSurface || (dark ? '#e2e3d9' : '#1a1d16'),
          muted: palette.onSurfaceVariant || (dark ? '#c4c8ba' : '#44483e'),
          dark: dark
        };
    }
  }
  function readerIsDark() { return readerPaperColors(settings.readerPaper).dark; }
  function uiIsDark() {
    if (typeof state !== 'undefined' && state.view === 'reader') return readerIsDark();
    return appIsDark();
  }
  function readerFontStack(typeface) {
    if (typeface === 'serif') {
      return '"Noto Serif SC", "Songti SC", "SimSun", Georgia, serif';
    }
    if (typeface === 'sans') {
      return '"Roboto", "Noto Sans SC", "Helvetica Neue", Arial, sans-serif';
    }
    return '"Roboto", "Noto Sans SC", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", system-ui, sans-serif';
  }
  var PALETTE_VARS = {
    primary: '--primary',
    onPrimary: '--on-primary',
    primaryContainer: '--primary-container',
    onPrimaryContainer: '--on-primary-container',
    secondaryContainer: '--secondary-container',
    onSecondaryContainer: '--on-secondary-container',
    surface: '--surface',
    surfaceLowest: '--surface-lowest',
    surfaceLow: '--surface-low',
    surfaceC: '--surface-c',
    surfaceHigh: '--surface-high',
    surfaceHighest: '--surface-highest',
    onSurface: '--on-surface',
    onSurfaceVariant: '--on-surface-variant',
    outline: '--outline',
    outlineVariant: '--outline-variant',
    error: '--error',
    errorContainer: '--error-container',
    onErrorContainer: '--on-error-container',
    inverseSurface: '--inverse-surface',
    onInverseSurface: '--on-inverse-surface'
  };
  function applyPalette(palette) {
    var root = document.documentElement;
    for (var key in PALETTE_VARS) {
      if (palette && palette[key]) root.style.setProperty(PALETTE_VARS[key], palette[key]);
    }
  }
  /// 阅读区的底色、字色、字体和行距覆盖在阅读区上，不改变书架外观。
  function applyReaderStyle() {
    if (!state || !state.stage) return;
    var colors = readerPaperColors(settings.readerPaper);
    var stage = state.stage;
    stage.style.background = colors.background;
    stage.style.color = colors.foreground;
    stage.style.setProperty('--on-surface', colors.foreground);
    stage.style.setProperty('--on-surface-variant', colors.muted);
    stage.style.setProperty('--reader-font', readerFontStack(settings.readerTypeface));
    stage.style.setProperty('--lh', String(settings.lineHeight));
  }
  function applyTheme() {
    var dark = uiIsDark();
    var root = document.documentElement;
    root.dataset.theme = dark ? 'dark' : 'light';
    applyPalette(paletteFor(dark));
    root.style.setProperty('--fs', settings.fontSize + 'px');
    root.style.setProperty('--lh', String(settings.lineHeight));
    root.style.setProperty('--reader-font', readerFontStack(settings.readerTypeface));
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', dark ? '#191B18' : '#F6F2E8');
    applyReaderStyle();
  }
  if (window.matchMedia) {
    try {
      window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', function () {
        applyTheme();
        if (state.view === 'reader' && cur() && cur().format === 'pdf') renderPdfPage();
      });
    } catch (e) { /* 旧浏览器忽略 */ }
  }

  /* ============ 弹层基础 ============ */

  var scrim = null;
  function ensureScrim(onClick) {
    if (scrim) return scrim;
    scrim = el('div', 'scrim');
    scrim.addEventListener('click', function () { if (onClick) onClick(); });
    document.body.appendChild(scrim);
    requestAnimationFrame(function () { scrim.classList.add('show'); });
    return scrim;
  }
  function removeScrim() {
    if (!scrim) return;
    var node = scrim;
    scrim = null;
    node.classList.remove('show');
    setTimeout(function () { node.remove(); }, 200);
  }
  function closeAllLayers() {
    if (menuEl) closeMenu();
    if (sheetEl) closeSheet();
    if (dialogEl) closeDialog();
  }

  /* 菜单 */
  var menuEl = null;
  function openMenu(items, anchor, onPick) {
    closeMenu();
    var rect = anchor.getBoundingClientRect();
    var menu = el('div', 'menu');
    items.forEach(function (item, index) {
      var row = el('button', 'menu-item' + (item.danger ? ' danger' : ''));
      row.type = 'button';
      row.innerHTML = icon(item.icon) + '<span>' + escapeHtml(item.title) + '</span>';
      if (item.disabled) row.disabled = true;
      row.addEventListener('click', function () {
        closeMenu();
        if (!item.disabled) onPick(index);
      });
      menu.appendChild(row);
    });
    document.body.appendChild(menu);
    var below = rect.bottom + window.scrollY + 4;
    var right = window.innerWidth - rect.right - window.scrollX;
    menu.style.top = below + 'px';
    menu.style.right = Math.max(6, right) + 'px';
    var box = menu.getBoundingClientRect();
    if (below + box.height > window.innerHeight - 8) {
      menu.style.top = '';
      menu.style.bottom = (window.innerHeight - rect.top + 4) + 'px';
      menu.classList.add('up');
    }
    ensureScrim(closeMenu);
    requestAnimationFrame(function () { menu.classList.add('show'); });
    menuEl = menu;
  }
  function closeMenu() {
    if (!menuEl) return;
    var node = menuEl;
    menuEl = null;
    node.classList.remove('show');
    setTimeout(function () { node.remove(); }, 140);
    removeScrim();
  }

  /* 底部弹层 */
  var sheetEl = null;
  function openSheet(build) {
    closeSheet();
    var sheet = el('div', 'sheet');
    sheet.appendChild(el('div', 'drag'));
    var body = el('div', 'sheet-body');
    sheet.appendChild(body);
    build(body, sheet);
    document.body.appendChild(sheet);
    ensureScrim(closeSheet);
    requestAnimationFrame(function () { sheet.classList.add('show'); });
    sheetEl = sheet;
    return sheet;
  }
  function closeSheet() {
    if (!sheetEl) return;
    var node = sheetEl;
    sheetEl = null;
    node.classList.remove('show');
    setTimeout(function () { node.remove(); }, 240);
    removeScrim();
  }

  /* 带标签页的底部弹层 */
  function openTabSheet(tabs, initial) {
    return openSheet(function (body, sheet) {
      sheet.classList.add('tabs');
      sheet.style.height = 'min(74vh, 620px)';
      var bar = el('div', 'tabbar');
      var panes = el('div', 'tabpanes');
      var buttons = [];
      tabs.forEach(function (tab, index) {
        var btn = el('button', 'tab' + (index === initial ? ' on' : ''));
        btn.type = 'button';
        btn.textContent = tab.title;
        btn.addEventListener('click', function () {
          buttons.forEach(function (other, otherIndex) {
            other.classList.toggle('on', otherIndex === index);
            panes.children[otherIndex].classList.toggle('on', otherIndex === index);
          });
        });
        buttons.push(btn);
        bar.appendChild(btn);
        panes.appendChild(el('div', 'tabpane' + (index === initial ? ' on' : '')));
      });
      body.appendChild(bar);
      body.appendChild(panes);
      tabs.forEach(function (tab, index) { tab.build(panes.children[index]); });
    });
  }

  /* 对话框 */
  var dialogEl = null;
  function openDialog(options) {
    closeDialog();
    var overlay = el('div', 'overlay');
    var dialog = el('div', 'dialog');
    var title = el('h2', null, options.title);
    dialog.appendChild(title);
    if (options.body) dialog.appendChild(options.body);
    var actions = el('div', 'actions');
    (options.actions || []).forEach(function (action) {
      var btn = el('button', action.filled ? 'filled-btn' : 'text-btn');
      btn.type = 'button';
      btn.textContent = action.label;
      btn.addEventListener('click', function () { if (action.onClick) action.onClick(closeDialog); });
      actions.appendChild(btn);
    });
    dialog.appendChild(actions);
    overlay.appendChild(dialog);
    document.body.appendChild(overlay);
    requestAnimationFrame(function () { dialog.classList.add('show'); });
    dialogEl = overlay;
    return { overlay: overlay, dialog: dialog };
  }
  function closeDialog() {
    if (!dialogEl) return;
    var node = dialogEl;
    dialogEl = null;
    var box = node.querySelector('.dialog');
    if (box) box.classList.remove('show');
    setTimeout(function () { node.remove(); }, 160);
    removeScrim();
  }
  function dialogField(options) {
    var field = el('div', 'field');
    var label = el('label', null, options.label);
    var input = el('input');
    input.type = options.type || 'text';
    input.inputMode = options.inputMode || 'numeric';
    input.value = options.value == null ? '' : String(options.value);
    field.appendChild(label);
    field.appendChild(input);
    var err = null;
    if (options.error) { err = el('div', 'err'); field.appendChild(err); }
    else if (options.helper) field.appendChild(el('div', 'helper', options.helper));
    return { field: field, input: input, setError: function (msg) { if (err) err.textContent = msg || ''; } };
  }

  /* SnackBar */
  var snackTimer = 0;
  function snack(message) {
    var old = document.querySelector('.snackbar');
    if (old) old.remove();
    var bar = el('div', 'snackbar', message);
    document.body.appendChild(bar);
    requestAnimationFrame(function () { bar.classList.add('show'); });
    clearTimeout(snackTimer);
    snackTimer = setTimeout(function () {
      bar.classList.remove('show');
      setTimeout(function () { bar.remove(); }, 220);
    }, 2400);
  }

  /* 滑块 */
  function makeSlider(options) {
    var root = el('div', 'slider' + (options.disabled ? ' disabled' : ''));
    var track = el('div', 'track');
    var fill = el('div', 'fill');
    var thumb = el('div', 'thumb');
    track.appendChild(fill);
    track.appendChild(thumb);
    root.appendChild(track);
    var min = options.min, max = options.max;
    function set(value, silent) {
      var ratio = max > min ? clamp((value - min) / (max - min), 0, 1) : 0;
      fill.style.width = (ratio * 100) + '%';
      thumb.style.left = (ratio * 100) + '%';
      if (!silent && options.onInput) options.onInput(min + ratio * (max - min));
    }
    set(options.value, true);
    if (!options.disabled) {
      function pick(event) {
        var rect = track.getBoundingClientRect();
        var ratio = clamp((event.clientX - rect.left) / Math.max(1, rect.width), 0, 1);
        var value = min + ratio * (max - min);
        set(value);
        if (options.onInput) options.onInput(value);
      }
      function move(event) { if (event.buttons || event.pointerType === 'touch') pick(event); }
      root.addEventListener('pointerdown', function (event) {
        root.setPointerCapture(event.pointerId);
        pick(event);
        var onMove = function (ev) { move(ev); };
        var onUp = function () {
          root.removeEventListener('pointermove', onMove);
          root.removeEventListener('pointerup', onUp);
          root.removeEventListener('pointercancel', onUp);
          if (options.onCommit) options.onCommit();
        };
        root.addEventListener('pointermove', onMove);
        root.addEventListener('pointerup', onUp);
        root.addEventListener('pointercancel', onUp);
      });
    }
    return {
      el: root,
      set: set,
      updateRange: function (nextMin, nextMax, nextValue) {
        min = nextMin; max = nextMax;
        set(nextValue, true);
      }
    };
  }

  /* ============ 视图状态 ============ */

  var app = document.getElementById('app');
  var state = {
    view: 'shelf',
    index: -1,
    page: 1,
    pageCount: 0,
    scale: 'fit',
    rawWidth: 0,
    renderToken: 0,
    doc: null,
    outlineRows: null,
    outlineLoaded: false,
    offset: 0,
    localMarks: [],
    topbar: null,
    bottombar: null,
    stage: null,
    slider: null,
    pageLabel: null
  };
  function cur() { return books[state.index] || null; }
  function labelOf(page) { return page + state.offset; }

  /* ============ 空态 ============ */

  function noBook() {
    document.title = '书页 · 分享阅读';
    applyTheme();
    app.innerHTML =
      '<div class="empty">' + icon('auto_stories', 84) +
      '<h1>未指定书本</h1><p class="code">error:no book</p>' +
      '<p class="hint">这个 HTML 没有内嵌任何书本。请让分享者重新导出，或在书页 App 中导入包含书本的分享文件。</p>' +
      '<p class="hint" style="margin-top:10px">还没有安装书页？用书页 App 的文件 → 导入，选择这个 HTML 即可把书加入书架。</p></div>';
  }

  /* ============ 书架 ============ */

  function hueOf(seed) {
    var h = 0;
    var text = String(seed);
    for (var i = 0; i < text.length; i++) h = ((h * 31) + text.charCodeAt(i)) | 0;
    return Math.abs(h) % 360;
  }
  function formatLabel(book) {
    return book.format === 'pdf' ? 'PDF' : book.format === 'markdown' ? 'Markdown' : '文本';
  }
  function renderShelf() {
    state.view = 'shelf';
    disposeDoc();
    document.title = '书页 · 分享阅读';
    applyTheme();
    app.innerHTML = '';
    var shelf = el('main', 'shelf');
    var grid = el('div', 'shelf-grid');
    books.forEach(function (book, index) {
      var card = el('button', 'book-card');
      card.type = 'button';
      var hue = hueOf(book.id || book.title);
      var hue2 = (hue + 18) % 360;
      var cover = el('div', 'cover');
      cover.style.background = 'linear-gradient(135deg, hsl(' + hue + ',34%,38%), hsl(' + hue2 + ',36%,26%))';
      if (typeof book.cover === 'string' && book.cover.indexOf('data:image/') === 0) {
        var img = el('img');
        img.alt = '';
        img.src = book.cover;
        cover.appendChild(img);
      } else {
        var initial = (book.title || '书').trim().charAt(0) || '书';
        cover.appendChild(el('span', 'initial', initial));
      }
      var pages = pageCountOf(book);
      var saved = settings.progress[book.id];
      var last = clamp(typeof saved === 'number' ? saved : (book.lastPage || 1), 1, Math.max(1, pages));
      var shelfOffset = typeof settings.offsets[book.id] === 'number'
        ? settings.offsets[book.id] : (book.pageOffset || 0);
      if (pages > 0 && last > 1) {
        var progress = el('div', 'progress');
        var bar = el('i');
        bar.style.width = (clamp(last / pages, 0, 1) * 100).toFixed(1) + '%';
        progress.appendChild(bar);
        cover.appendChild(progress);
      }
      var info = el('div', 'card-info');
      info.appendChild(el('div', 't', book.title));
      var prefix = book.format === 'pdf' ? '' : formatLabel(book) + ' · ';
      var where = pages > 0
        ? (last > 1 ? '读到第 ' + (last + shelfOffset) + ' / ' + (pages + shelfOffset) + ' 页' : '共 ' + pages + ' 页')
        : '内容未分页';
      info.appendChild(el('div', 's', prefix + where + ' · ' + formatFileSize(book.size)));
      card.appendChild(cover);
      card.appendChild(info);
      card.addEventListener('click', function () { openBook(index); });
      grid.appendChild(card);
    });
    shelf.appendChild(grid);
    app.appendChild(shelf);
  }
  function pageCountOf(book) {
    if (book.format === 'pdf') return book.pages || 0;
    return Array.isArray(book.pages) ? book.pages.length : 0;
  }

  /* ============ 阅读器骨架 ============ */

  function disposeDoc() {
    if (state.doc && state.doc.destroy) {
      try { state.doc.destroy(); } catch (e) { /* 忽略 */ }
    }
    state.doc = null;
    state.page = 1;
    state.pageCount = 0;
    state.scale = 'fit';
    state.rawWidth = 0;
    state.outlineRows = null;
    state.outlineLoaded = false;
    state.renderToken++;
  }

  function openBook(index) {
    var book = books[index];
    if (!book) return;
    disposeDoc();
    closeAllLayers();
    state.view = 'reader';
    state.index = index;
    state.offset = typeof settings.offsets[book.id] === 'number'
      ? settings.offsets[book.id]
      : (book.pageOffset || 0);
    state.localMarks = (settings.bookmarks[book.id] || []).filter(function (mark) {
      return mark && typeof mark.page === 'number';
    });
    // 把分享里带的书签并入本地列表，之后可以继续添加或删除。
    (book.bookmarks || []).forEach(function (mark) {
      if (!mark || typeof mark.page !== 'number') return;
      var exists = state.localMarks.some(function (other) { return other.page === mark.page; });
      if (!exists) state.localMarks.push({ page: mark.page, title: mark.title || ('第 ' + labelOfStatic(book, mark.page) + ' 页') });
    });
    var savedPage = settings.progress[book.id];
    if (typeof savedPage !== 'number') savedPage = book.lastPage;
    state.page = clamp(savedPage || 1, 1, Math.max(1, pageCountOf(book) || 1));
    document.title = book.title + ' · 书页分享';
    app.innerHTML = '';
    var topbar = el('header', 'topbar');
    var back = el('button', 'icon-btn');
    back.type = 'button';
    back.title = '返回书架';
    back.innerHTML = icon('arrow_back');
    back.addEventListener('click', renderShelf);
    var titles = el('div', 'titles');
    titles.appendChild(el('div', 'title', book.title));
    var subtitle = el('div', 'subtitle');
    titles.appendChild(subtitle);
    var mark = el('button', 'icon-btn');
    mark.type = 'button';
    var more = el('button', 'icon-btn');
    more.type = 'button';
    more.title = '更多';
    more.innerHTML = icon('more_vert');
    topbar.appendChild(back);
    topbar.appendChild(titles);
    topbar.appendChild(mark);
    topbar.appendChild(more);
    var stage = el('main', 'stage');
    var bottombar = el('div', 'bottombar');
    app.appendChild(topbar);
    app.appendChild(stage);
    app.appendChild(bottombar);
    state.topbar = topbar;
    state.stage = stage;
    state.bottombar = bottombar;
    state.subtitle = subtitle;
    state.markBtn = mark;
    more.addEventListener('click', function () { openReaderMenu(more); });
    attachSwipe(stage);
    mark.addEventListener('click', toggleBookmark);
    applyTheme();

    if (book.format === 'pdf') openPdf(book);
    else openPaged(book);
  }
  function labelOfStatic(book, page) {
    return page + (book.pageOffset || 0);
  }

  function updateTopbar() {
    var book = cur();
    if (!book || !state.subtitle) return;
    var chapter = null;
    var chapters = book.chapters || [];
    for (var i = 0; i < chapters.length; i++) {
      if (chapters[i].page <= state.page) chapter = chapters[i];
    }
    state.subtitle.textContent = chapter ? chapter.title : '';
    var marked = state.localMarks.some(function (other) { return other.page === state.page; });
    state.markBtn.title = marked ? '移除本页书签' : '为本页添加书签';
    state.markBtn.classList.toggle('on', marked);
    state.markBtn.innerHTML = icon(marked ? 'bookmark' : 'bookmark_border');
  }

  function openReaderMenu(anchor) {
    var book = cur();
    if (!book) return;
    var items = [
      { icon: 'numbers', title: '跳页' },
      { icon: 'toc', title: '目录与书签' },
      { icon: 'tag', title: '设置页码起点' },
      { icon: 'tune', title: '阅读设置' }
    ];
    if (book.format === 'pdf') {
      items.push({ icon: 'zoom_in', title: '放大' });
      items.push({ icon: 'zoom_out', title: '缩小' });
      items.push({ icon: 'fit_screen', title: '适合宽度' });
    } else {
      items.push({ icon: 'text_decrease', title: '缩小字号' });
      items.push({ icon: 'text_increase', title: '放大字号' });
    }
    openMenu(items, anchor, function (index) {
      switch (items[index].title) {
        case '跳页': showJumpDialog(); break;
        case '目录与书签': showContentsSheet(); break;
        case '设置页码起点': showOffsetDialog(); break;
        case '阅读设置': showSettingsSheet(); break;
        case '放大': zoomBy(1.15); break;
        case '缩小': zoomBy(1 / 1.15); break;
        case '适合宽度': state.scale = 'fit'; renderPdfPage(); break;
        case '缩小字号': changeFontSize(-1); break;
        case '放大字号': changeFontSize(1); break;
      }
    });
  }

  function changeFontSize(delta) {
    settings.fontSize = clamp(settings.fontSize + delta, 13, 28);
    saveSettings();
    applyTheme();
    snack('字号 ' + Math.round(settings.fontSize));
  }

  function toggleBookmark() {
    var book = cur();
    if (!book) return;
    var existing = null;
    state.localMarks.forEach(function (mark) {
      if (mark.page === state.page) existing = mark;
    });
    if (existing) {
      state.localMarks = state.localMarks.filter(function (mark) { return mark !== existing; });
      settings.bookmarks[book.id] = state.localMarks;
      saveSettings();
      updateTopbar();
      snack('已移除书签');
      return;
    }
    var field = dialogField({ label: '标题', value: '第 ' + labelOf(state.page) + ' 页', type: 'text', inputMode: 'text' });
    openDialog({
      title: '添加书签',
      body: field.field,
      actions: [
        { label: '取消' },
        {
          label: '添加', filled: true,
          onClick: function (close) {
            var title = field.input.value.trim();
            state.localMarks.push({ page: state.page, title: title || ('第 ' + labelOf(state.page) + ' 页') });
            settings.bookmarks[book.id] = state.localMarks;
            saveSettings();
            updateTopbar();
            snack('已添加书签');
            close();
          }
        }
      ]
    });
  }

  /* ============ 跳页 / 页码起点 ============ */

  function showJumpDialog() {
    var book = cur();
    if (!book || !state.pageCount) return;
    var first = labelOf(1);
    var last = labelOf(state.pageCount);
    var body = el('div');
    body.appendChild(el('div', 'body', '当前第 ' + labelOf(state.page) + ' 页，共 ' + state.pageCount + ' 页。'));
    var field = dialogField({
      label: '显示页码',
      value: labelOf(state.page),
      error: true,
      helper: '输入第 ' + first + '–' + last + ' 页之间的页码'
    });
    body.appendChild(field.field);
    function submit(close) {
      var raw = field.input.value.trim();
      var value = Number(raw);
      if (!raw || !isFinite(value)) { field.setError('请输入页码数字'); return; }
      var page = Math.round(value) - state.offset;
      if (page < 1 || page > state.pageCount) {
        field.setError('请输入第 ' + first + '–' + last + ' 页之间的页码');
        return;
      }
      goToPage(page);
      close();
    }
    field.input.addEventListener('keydown', function (event) {
      if (event.key === 'Enter') submit(closeDialog);
    });
    openDialog({
      title: '跳页',
      body: body,
      actions: [
        { label: '取消' },
        { label: '跳转', filled: true, onClick: submit }
      ]
    });
    setTimeout(function () { field.input.focus(); }, 60);
  }

  function showOffsetDialog() {
    var book = cur();
    if (!book || !state.pageCount) return;
    var page = state.page;
    var standard = book.pageOffset || 0;
    var body = el('div');
    body.appendChild(el('div', 'body',
      '物理第 ' + page + ' 页现在显示为第 ' + labelOf(page) + ' 页。' +
      '在这里填上它应该显示的页码，全书会按新的起点重新标注。'));
    var field = dialogField({
      label: '这一页显示的页码',
      value: labelOf(page),
      helper: '可以是 0 或负数，用于前言、封面等不编号的页面。'
    });
    body.appendChild(field.field);
    openDialog({
      title: '设置页码起点',
      body: body,
      actions: [
        {
          label: '恢复标准页码',
          onClick: function (close) {
            state.offset = standard;
            settings.offsets[book.id] = standard;
            saveSettings();
            refreshChrome();
            close();
          }
        },
        { label: '取消' },
        {
          label: '保存', filled: true,
          onClick: function (close) {
            var value = Number(field.input.value.trim());
            if (!isFinite(value)) return;
            state.offset = Math.round(value) - page;
            settings.offsets[book.id] = state.offset;
            saveSettings();
            refreshChrome();
            snack('第 ' + page + ' 页现在显示为第 ' + Math.round(value) + ' 页');
            close();
          }
        }
      ]
    });
    setTimeout(function () { field.input.focus(); }, 60);
  }

  /* ============ 阅读设置 ============ */

  function showSettingsSheet() {
    var book = cur();
    if (!book) return;
    var isPdf = book.format === 'pdf';
    var seedNames = [
      { value: '5b6b4a', label: '橄榄' },
      { value: '3e6b6b', label: '黛青' },
      { value: '3a5e8c', label: '湖蓝' },
      { value: '8a5a1f', label: '琥珀' },
      { value: '6b3f6e', label: '梅紫' },
      { value: '4a4a4a', label: '石墨' }
    ];
    var papers = [
      { value: 'paper', label: '纸感' },
      { value: 'warm', label: '暖黄' },
      { value: 'white', label: '纯白' },
      { value: 'night', label: '暗夜' }
    ];
    var typefaces = [
      { value: 'system', label: '默认' },
      { value: 'serif', label: '衬线' },
      { value: 'sans', label: '无衬线' }
    ];
    function segmented(options, current, onPick) {
      var seg = el('div', 'seg');
      options.forEach(function (option) {
        var btn = el('button', option.value === current ? 'on' : '');
        btn.type = 'button';
        btn.textContent = option.label;
        btn.addEventListener('click', function () {
          onPick(option.value);
          Array.prototype.forEach.call(seg.children, function (child, index) {
            child.classList.toggle('on', options[index].value === option.value);
          });
        });
        seg.appendChild(btn);
      });
      return seg;
    }
    function labelRow(text, valueText) {
      var row = el('div', 'row');
      row.appendChild(el('div', 'grow', text));
      if (valueText != null) row.appendChild(el('span', 'val', valueText));
      return row;
    }
    openSheet(function (body) {
      var appearance = el('div', 'group');
      appearance.appendChild(el('div', 'group-title', '外观'));
      var modes = [
        { value: '', label: '跟随系统' },
        { value: 'light', label: '日间' },
        { value: 'dark', label: '夜间' }
      ];
      appearance.appendChild(segmented(modes, settings.theme, function (value) {
        settings.theme = value;
        saveSettings();
        applyTheme();
        if (isPdf) renderPdfPage();
      }));
      body.appendChild(appearance);

      var colorGroup = el('div', 'group');
      colorGroup.appendChild(el('div', 'group-title', '主题色'));
      var swatches = el('div', 'swatches');
      seedNames.forEach(function (seed) {
        var dot = el('button', 'swatch' + (settings.seedColor === seed.value ? ' on' : ''));
        dot.type = 'button';
        dot.title = seed.label;
        dot.setAttribute('aria-label', seed.label);
        dot.style.background = '#' + seed.value;
        dot.addEventListener('click', function () {
          settings.seedColor = seed.value;
          saveSettings();
          applyTheme();
          Array.prototype.forEach.call(swatches.children, function (child, index) {
            child.classList.toggle('on', seedNames[index].value === settings.seedColor);
          });
          if (isPdf) renderPdfPage();
        });
        swatches.appendChild(dot);
      });
      colorGroup.appendChild(swatches);
      body.appendChild(colorGroup);

      var paperGroup = el('div', 'group');
      paperGroup.appendChild(el('div', 'group-title', '阅读底色'));
      paperGroup.appendChild(segmented(papers, settings.readerPaper, function (value) {
        settings.readerPaper = value;
        saveSettings();
        applyTheme();
        if (isPdf) renderPdfPage();
      }));
      body.appendChild(paperGroup);

      if (!isPdf) {
        var typeGroup = el('div', 'group');
        typeGroup.appendChild(el('div', 'group-title', '阅读字体'));
        typeGroup.appendChild(segmented(typefaces, settings.readerTypeface, function (value) {
          settings.readerTypeface = value;
          saveSettings();
          applyTheme();
        }));
        body.appendChild(typeGroup);

        var sizeGroup = el('div', 'group');
        var sizeRow = labelRow('字号', String(Math.round(settings.fontSize)));
        sizeGroup.appendChild(sizeRow);
        sizeGroup.appendChild(makeSlider({
          min: 13, max: 28, value: settings.fontSize,
          onInput: function (v) {
            settings.fontSize = Math.round(v);
            sizeRow.lastChild.textContent = String(Math.round(v));
            applyTheme();
          },
          onCommit: saveSettings
        }).el);
        body.appendChild(sizeGroup);

        var lineGroup = el('div', 'group');
        var lineRow = labelRow('行距', settings.lineHeight.toFixed(2));
        lineGroup.appendChild(lineRow);
        lineGroup.appendChild(makeSlider({
          min: 1.3, max: 2.4, value: settings.lineHeight,
          onInput: function (v) {
            settings.lineHeight = Math.round(v * 100) / 100;
            lineRow.lastChild.textContent = settings.lineHeight.toFixed(2);
            applyTheme();
          },
          onCommit: saveSettings
        }).el);
        body.appendChild(lineGroup);
      }
      body.appendChild(el('div', 'note',
        '这些阅读设置只保存在这台设备上，不会改动分享文件。' +
        (isPdf ? 'PDF 的底色会一并用于页面渲染；图片不会随夜间反色。'
               : '文本内容只保存在这台设备上，分享时请自行确认版权。')));
    });
  }

  /* ============ 目录与书签 ============ */

  function showContentsSheet() {
    var book = cur();
    if (!book) return;
    var isPdf = book.format === 'pdf';
    var tabs = [];
    if (isPdf) {
      tabs.push({ title: 'PDF 目录', build: function (pane) { buildOutlinePane(pane); } });
    }
    tabs.push({ title: '章节', build: function (pane) { buildChaptersPane(pane, book); } });
    tabs.push({ title: '书签', build: function (pane) { buildBookmarksPane(pane, book); } });
    openTabSheet(tabs, 0);
  }

  function buildOutlinePane(pane) {
    var book = cur();
    if (!book || !state.doc) {
      pane.appendChild(el('div', 'empty-tab', '这份 PDF 没有自带目录。'));
      return;
    }
    if (state.outlineRows) {
      appendOutlineRows(pane, state.outlineRows);
      return;
    }
    var loading = el('div', 'center');
    loading.style.flex = 'none';
    loading.style.padding = '32px 16px';
    loading.innerHTML = '<div class="spinner"></div><p>正在读取目录…</p>';
    pane.appendChild(loading);
    resolveOutline(state.doc).then(function (rows) {
      state.outlineRows = rows;
      if (!pane.isConnected) return;
      pane.innerHTML = '';
      if (!rows.length) pane.appendChild(el('div', 'empty-tab', '这份 PDF 没有自带目录。'));
      else appendOutlineRows(pane, rows);
    }).catch(function () {
      if (!pane.isConnected) return;
      pane.innerHTML = '';
      pane.appendChild(el('div', 'empty-tab', '这份 PDF 没有自带目录。'));
    });
  }
  function appendOutlineRows(pane, rows) {
    rows.forEach(function (row) {
      var tile = el('button', 'tile' + (row.depth > 0 ? ' d' + Math.min(3, row.depth + 1) : ''));
      tile.type = 'button';
      var mid = el('div', 'mid');
      mid.appendChild(el('span', 't', row.title || '未命名'));
      mid.appendChild(el('span', 's', row.page == null ? '无页码' : '第 ' + labelOf(row.page) + ' 页'));
      tile.appendChild(el('span', 'lead', icon('toc')));
      tile.appendChild(mid);
      if (row.page == null) tile.disabled = true;
      else tile.addEventListener('click', function () { goToPage(row.page); closeSheet(); });
      pane.appendChild(tile);
    });
  }
  function resolveOutline(doc) {
    return doc.getOutline().then(function (items) {
      if (!items || !items.length) return [];
      return collectOutline(doc, items, 0);
    });
  }
  function collectOutline(doc, items, depth) {
    var rows = [];
    var chain = Promise.resolve();
    items.forEach(function (item) {
      chain = chain.then(function () {
        return Promise.resolve(item.dest).then(function (dest) {
          var work = dest;
          if (typeof work === 'string') work = doc.getDestination(work);
          return Promise.resolve(work).then(function (explicit) {
            if (!Array.isArray(explicit) || !explicit.length) return null;
            return doc.getPageIndex(explicit[0]).then(function (index) {
              return index + 1;
            }).catch(function () { return null; });
          });
        }).then(function (page) {
          rows.push({ title: (item.title || '').trim(), page: page, depth: depth });
          if (item.items && item.items.length) {
            return collectOutline(doc, item.items, depth + 1).then(function (children) {
              rows.push.apply(rows, children);
            });
          }
        });
      });
    });
    return chain.then(function () { return rows; });
  }

  function buildChaptersPane(pane, book) {
    var chapters = (book.chapters || []).filter(function (c) { return c && typeof c.page === 'number'; });
    if (!chapters.length) {
      pane.appendChild(el('div', 'empty-tab', '这本书还没有添加章节。'));
      return;
    }
    chapters.forEach(function (chapter) {
      var tile = el('button', 'tile' + (chapter.level > 0 ? ' d2' : ''));
      tile.type = 'button';
      var mid = el('div', 'mid');
      mid.appendChild(el('span', 't', chapter.title || '未命名'));
      mid.appendChild(el('span', 's', '第 ' + labelOf(chapter.page) + ' 页'));
      tile.appendChild(el('span', 'lead', icon(chapter.level > 0 ? 'format_list_bulleted' : 'menu_book')));
      tile.appendChild(mid);
      tile.addEventListener('click', function () { goToPage(chapter.page); closeSheet(); });
      pane.appendChild(tile);
    });
  }

  function buildBookmarksPane(pane, book) {
    if (!state.localMarks.length) {
      pane.appendChild(el('div', 'empty-tab', '还没有书签。在阅读页点右上角的书签按钮添加。'));
      return;
    }
    var sorted = state.localMarks.slice().sort(function (a, b) { return a.page - b.page; });
    sorted.forEach(function (mark) {
      var tile = el('button', 'tile');
      tile.type = 'button';
      var mid = el('div', 'mid');
      mid.appendChild(el('span', 't', mark.title || ('第 ' + labelOf(mark.page) + ' 页')));
      mid.appendChild(el('span', 's', '第 ' + labelOf(mark.page) + ' 页'));
      tile.appendChild(el('span', 'lead', icon('bookmark')));
      tile.appendChild(mid);
      var remove = el('button', 'icon-btn tail');
      remove.type = 'button';
      remove.title = '删除书签';
      remove.innerHTML = icon('delete_outline');
      remove.addEventListener('click', function (event) {
        event.stopPropagation();
        state.localMarks = state.localMarks.filter(function (other) { return other !== mark; });
        settings.bookmarks[book.id] = state.localMarks;
        saveSettings();
        updateTopbar();
        tile.remove();
        if (!state.localMarks.length) pane.innerHTML = '';
        if (!state.localMarks.length) buildBookmarksPane(pane, book);
        snack('已移除书签');
      });
      tile.appendChild(remove);
      tile.addEventListener('click', function () { goToPage(mark.page); closeSheet(); });
      pane.appendChild(tile);
    });
  }

  /* ============ PDF 阅读 ============ */

  var pdfCanvas = null;
  var pdfRendering = false;
  var pdfPending = false;

  function openPdf(book) {
    var token = state.renderToken;
    state.pageCount = book.pages || 0;
    state.stage.innerHTML = '<div class="center"><div class="spinner"></div><p>正在打开 PDF…</p></div>';
    if (!window.pdfjsLib) {
      state.stage.innerHTML = '<div class="center"><p>当前分享文件缺少 PDF 阅读组件。</p></div>';
      return;
    }
    var task = pdfjsLib.getDocument({
      data: bytesOf(book.data),
      isEvalSupported: false,
      CMapReaderFactory: CMapFactory,
      StandardFontDataFactory: FontFactory
    });
    task.promise.then(function (doc) {
      if (token !== state.renderToken) { doc.destroy(); return; }
      state.doc = doc;
      state.pageCount = doc.numPages;
      state.page = clamp(state.page, 1, state.pageCount);
      buildPdfStage();
      renderPdfPage();
    }).catch(function (err) {
      if (token !== state.renderToken) return;
      state.stage.innerHTML = '<div class="center"><p>无法打开这本 PDF：' +
        escapeHtml(err && err.message ? err.message : '未知错误') + '</p></div>';
    });
  }

  function buildPdfStage() {
    var stage = state.stage;
    stage.innerHTML = '';
    var wrap = el('div', 'pages');
    pdfCanvas = document.createElement('canvas');
    wrap.appendChild(pdfCanvas);
    stage.appendChild(wrap);
    buildPdfBottombar();
    updateTopbar();
  }

  function buildPdfBottombar() {
    var bar = state.bottombar;
    bar.innerHTML = '';
    var sliderRow = el('div', 'slider-row');
    var slider = makeSlider({
      min: 1, max: Math.max(2, state.pageCount), value: state.page,
      onInput: function (value) {
        state.page = Math.round(value);
        updatePageLabel();
        updateTopbar();
      },
      onCommit: function () { renderPdfPage(); }
    });
    sliderRow.appendChild(slider.el);
    bar.appendChild(sliderRow);
    var pager = el('div', 'pager');
    var prev = el('button', 'icon-btn');
    prev.type = 'button';
    prev.title = '上一页';
    prev.innerHTML = icon('chevron_left');
    prev.addEventListener('click', function () { turn(-1); });
    var label = el('button', 'text-btn');
    label.type = 'button';
    label.title = '跳页';
    var next = el('button', 'icon-btn');
    next.type = 'button';
    next.title = '下一页';
    next.innerHTML = icon('chevron_right');
    next.addEventListener('click', function () { turn(1); });
    label.addEventListener('click', showJumpDialog);
    pager.appendChild(prev);
    pager.appendChild(label);
    pager.appendChild(next);
    bar.appendChild(pager);
    state.slider = slider;
    state.pageLabel = label;
    state.prevBtn = prev;
    state.nextBtn = next;
    updatePageLabel();
  }

  function updatePageLabel() {
    if (state.pageLabel) {
      state.pageLabel.innerHTML = '<span class="num">第 ' + labelOf(state.page) + ' 页 / 共 ' +
        state.pageCount + ' 页</span>';
    }
    if (state.slider) state.slider.set(clamp(state.page, 1, Math.max(2, state.pageCount)), true);
    if (state.prevBtn) state.prevBtn.disabled = state.page <= 1;
    if (state.nextBtn) state.nextBtn.disabled = state.page >= state.pageCount;
  }

  function refreshChrome() {
    updateTopbar();
    if (cur() && cur().format === 'pdf') updatePageLabel();
    else buildDocBottombar();
  }

  function renderPdfPage() {
    if (!state.doc) return;
    if (pdfRendering) { pdfPending = true; return; }
    var token = state.renderToken;
    var pageNumber = clamp(state.page, 1, state.pageCount);
    if (!pdfCanvas) { buildPdfStage(); }
    pdfRendering = true;
    state.doc.getPage(pageNumber).then(function (page) {
      if (token !== state.renderToken) return;
      var viewport = page.getViewport({ scale: 1 });
      state.rawWidth = viewport.width;
      var available = Math.max(280, Math.min(state.stage.clientWidth - 32, 980));
      var ratio = window.devicePixelRatio || 1;
      var scale = state.scale === 'fit' ? available / viewport.width : state.scale;
      var scaled = page.getViewport({ scale: scale * ratio });
      pdfCanvas.width = Math.ceil(scaled.width);
      pdfCanvas.height = Math.ceil(scaled.height);
      pdfCanvas.style.width = Math.ceil(scaled.width / ratio) + 'px';
      pdfCanvas.style.height = Math.ceil(scaled.height / ratio) + 'px';
      var renderParams = { canvasContext: pdfCanvas.getContext('2d'), viewport: scaled };
      if (readerIsDark()) {
        var colors = readerPaperColors(settings.readerPaper);
        renderParams.pageColors = { background: colors.background, foreground: colors.foreground };
      }
      return page.render(renderParams).promise.then(function () {
        if (token !== state.renderToken) return;
        updatePageLabel();
        updateTopbar();
      });
    }).catch(function () {
      if (token === state.renderToken) {
        state.stage.innerHTML = '<div class="center"><p>这一页无法显示。</p></div>';
      }
    }).then(function () {
      if (token !== state.renderToken) return;
      pdfRendering = false;
      if (pdfPending) { pdfPending = false; renderPdfPage(); }
    });
  }

  function fitWidth() {
    state.scale = 'fit';
    renderPdfPage();
  }
  function zoomBy(factor) {
    if (state.scale === 'fit') {
      var available = Math.max(280, Math.min(state.stage.clientWidth - 32, 980));
      state.scale = state.rawWidth ? available / state.rawWidth : 1;
    }
    state.scale = clamp(state.scale * factor, 0.35, 4);
    renderPdfPage();
  }
  function turn(delta) {
    if (!state.pageCount) return;
    var next = clamp(state.page + delta, 1, state.pageCount);
    if (next === state.page) return;
    state.page = next;
    if (cur() && cur().format === 'pdf') { renderPdfPage(); saveProgress(); }
    else { renderDocPage(); buildDocBottombar(); updateTopbar(); saveProgress(); }
  }
  function goToPage(page) {
    if (!state.pageCount) return;
    state.page = clamp(page, 1, state.pageCount);
    if (cur() && cur().format === 'pdf') { renderPdfPage(); saveProgress(); }
    else { renderDocPage(); buildDocBottombar(); updateTopbar(); saveProgress(); }
  }
  function saveProgress() {
    var book = cur();
    if (!book) return;
    settings.progress[book.id] = state.page;
    saveSettings();
  }

  /* ============ 文本 / Markdown 阅读 ============ */

  function openPaged(book) {
    state.pageCount = pageCountOf(book);
    state.page = clamp(state.page, 1, Math.max(1, state.pageCount));
    renderDocPage();
    buildDocBottombar();
    updateTopbar();
  }

  function sanitizeFragment(html) {
    if (window.DOMPurify && window.DOMPurify.sanitize) {
      return window.DOMPurify.sanitize(html);
    }
    return html;
  }
  function decorate(article) {
    // 任务列表：把 checkbox 换成与 App 相同的 ☑ / ☐。
    article.querySelectorAll('li input[type="checkbox"]').forEach(function (box) {
      var span = el('span', 'task', box.checked || box.hasAttribute('checked') ? '☑' : '☐');
      box.replaceWith(span);
    });
    // 不加载网络图片，与 App 一致只显示占位文字。
    article.querySelectorAll('img').forEach(function (img) {
      var alt = img.getAttribute('alt') || '';
      var span = el('span', 'ph', alt ? '〔图片：' + alt + '〕' : '〔图片〕');
      img.replaceWith(span);
    });
    article.querySelectorAll('a[href]').forEach(function (a) {
      try {
        var url = new URL(a.getAttribute('href'), location.href);
        if (url.protocol !== 'http:' && url.protocol !== 'https:' && url.protocol !== 'mailto:') {
          a.removeAttribute('href');
        } else {
          a.target = '_blank';
          a.rel = 'noopener noreferrer';
        }
      } catch (e) { a.removeAttribute('href'); }
    });
  }

  function renderDocPage() {
    var book = cur();
    if (!book) return;
    var stage = state.stage;
    stage.innerHTML = '';
    var page = el('div', 'doc-page');
    var article = el('article', 'prose' + (book.format === 'text' ? ' plain' : ''));
    var html = Array.isArray(book.pages) && book.pages.length
      ? book.pages[clamp(state.page, 1, book.pages.length) - 1]
      : '';
    if (book.format === 'text') {
      article.textContent = String(html);
    } else {
      article.innerHTML = sanitizeFragment(String(html));
      decorate(article);
    }
    page.appendChild(article);
    stage.appendChild(page);
    stage.scrollTop = 0;
  }

  function buildDocBottombar() {
    var book = cur();
    var bar = state.bottombar;
    if (!book) return;
    bar.innerHTML = '';
    var row = el('div', 'pager');
    row.style.display = 'flex';
    var prev = el('button', 'icon-btn');
    prev.type = 'button';
    prev.title = '上一页';
    prev.innerHTML = icon('chevron_left');
    prev.addEventListener('click', function () { turn(-1); });
    var slider = makeSlider({
      min: 1, max: Math.max(2, state.pageCount), value: state.page,
      onInput: function (value) {
        state.page = Math.round(value);
        updatePageLabel();
        updateTopbar();
      },
      onCommit: function () { renderDocPage(); updateTopbar(); saveProgress(); }
    });
    var label = el('button', 'text-btn');
    label.type = 'button';
    label.title = '跳页';
    label.addEventListener('click', showJumpDialog);
    var next = el('button', 'icon-btn');
    next.type = 'button';
    next.title = '下一页';
    next.innerHTML = icon('chevron_right');
    next.addEventListener('click', function () { turn(1); });
    row.appendChild(prev);
    row.appendChild(slider.el);
    row.appendChild(label);
    row.appendChild(next);
    bar.appendChild(row);
    state.slider = slider;
    state.pageLabel = label;
    state.prevBtn = prev;
    state.nextBtn = next;
    updatePageLabel();
  }

  /* ============ PDF.js 资源工厂 ============ */

  var resourceCache = null;
  function resources() {
    if (resourceCache) return resourceCache;
    resourceCache = {};
    var holder = document.getElementById('bookleaf-resources');
    if (!holder) return resourceCache;
    try {
      var parsed = JSON.parse(holder.textContent || '{}');
      if (parsed && typeof parsed === 'object') resourceCache = parsed;
    } catch (e) { resourceCache = {}; }
    return resourceCache;
  }
  function base64Bytes(text) {
    var binary = atob(text);
    var bytes = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  }
  function bytesOf(base64) { return base64Bytes(base64); }
  function CMapFactory() {}
  CMapFactory.prototype.fetch = function (params) {
    var store = resources().cmaps || {};
    var name = params && params.name ? params.name : '';
    var packed = store[name + '.bcmap'];
    if (!packed) return Promise.reject(new Error('缺少字形映射：' + name));
    return Promise.resolve({
      cMapData: base64Bytes(packed),
      compressionType: pdfjsLib.CMapCompressionType.BINARY
    });
  };
  function FontFactory() {}
  FontFactory.prototype.fetch = function (params) {
    var store = resources().fonts || {};
    var name = params && params.filename ? params.filename : '';
    var packed = store[name];
    if (!packed) return Promise.reject(new Error('缺少字体：' + name));
    return Promise.resolve(base64Bytes(packed));
  };

  /* ============ 滑动翻页 ============ */

  function attachSwipe(stage) {
    var startX = 0, startY = 0, startAt = 0, tracking = false, pointerId = null;
    var startScrollLeft = 0, panning = false;
    stage.addEventListener('pointerdown', function (event) {
      if (event.pointerType === 'mouse' && event.button !== 0) return;
      if (dialogEl || sheetEl || menuEl) return;
      if (event.target && event.target.closest &&
          event.target.closest('input, textarea, .slider, .topbar, .bottombar')) return;
      tracking = true;
      pointerId = event.pointerId;
      startX = event.clientX;
      startY = event.clientY;
      startAt = Date.now();
      startScrollLeft = stage.scrollLeft;
      panning = false;
    });
    // 放大后的 PDF 超出阅读区宽度时，横向拖动先滚动画布，滚到边缘再翻转。
    stage.addEventListener('pointermove', function (event) {
      if (!tracking || event.pointerId !== pointerId) return;
      if (stage.scrollWidth <= stage.clientWidth + 2) return;
      var dx = event.clientX - startX;
      var dy = event.clientY - startY;
      if (Math.abs(dx) < Math.abs(dy) * 1.2) return;
      panning = true;
      stage.scrollLeft = startScrollLeft - dx;
    });
    stage.addEventListener('pointerup', function (event) {
      if (!tracking || event.pointerId !== pointerId) return;
      tracking = false;
      pointerId = null;
      if (dialogEl || sheetEl || menuEl) return;
      if (event.target && event.target.closest &&
          event.target.closest('input, textarea, .slider, .topbar, .bottombar')) return;
      var dx = event.clientX - startX;
      var dy = event.clientY - startY;
      var elapsed = Math.max(1, Date.now() - startAt);
      panning = false;
      if (Math.abs(dx) < 48 || Math.abs(dx) < Math.abs(dy) * 1.4 || Math.abs(dy) > 80) return;
      if (elapsed > 800 && Math.abs(dx) < 120) return;
      // 放大后的画布从中间开始拖动时只平移；已经贴到边缘还继续拖才翻页。
      if (stage.scrollWidth > stage.clientWidth + 2) {
        var atStart = startScrollLeft <= 4;
        var atEnd = startScrollLeft + stage.clientWidth >= stage.scrollWidth - 4;
        if (dx < 0 ? !atEnd : !atStart) return;
      }
      turn(dx < 0 ? 1 : -1);
    });
    stage.addEventListener('pointercancel', function () {
      tracking = false;
      pointerId = null;
      panning = false;
    });
  }

  /* ============ 事件 ============ */

  document.addEventListener('keydown', function (event) {
    if (state.view !== 'reader' || dialogEl) return;
    var book = cur();
    if (!book) return;
    if (event.target && /input|textarea/i.test(event.target.tagName)) return;
    if (event.key === 'ArrowRight' || event.key === 'PageDown' ||
        (event.key === ' ' && book.format === 'pdf')) {
      event.preventDefault();
      turn(1);
    } else if (event.key === 'ArrowLeft' || event.key === 'PageUp') {
      event.preventDefault();
      turn(-1);
    }
  });
  window.addEventListener('resize', function () {
    if (state.view === 'reader' && cur() && cur().format === 'pdf' && state.scale === 'fit') {
      renderPdfPage();
    }
  });

  /* ============ 启动 ============ */

  applyTheme();
  if (books.length) renderShelf();
  else noBook();
}).call(window);
