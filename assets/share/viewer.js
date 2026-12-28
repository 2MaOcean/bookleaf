(function () {
  'use strict';
  var dataEl = document.getElementById('bookleaf-books');
  var app = document.getElementById('app');
  var books = [];
  if (dataEl) {
    try {
      var raw = JSON.parse(dataEl.textContent || '[]');
      if (Array.isArray(raw)) books = raw.filter(function (b) { return b && typeof b.title === 'string'; });
    } catch (e) {
      books = [];
    }
  }
  function noBook() {
    app.innerHTML =
      '<div class="empty"><div class="empty-icon">📭</div><h1>未指定书本</h1>' +
      '<p class="code">error:no book</p>' +
      '<p class="hint">这个 HTML 没有内嵌任何书本。请让分享者重新导出，或在书页 App 中导入包含书本的分享文件。</p>' +
      '<p class="hint">还没有安装书页？用书页 App 的文件 → 导入，选择这个 HTML 即可把书加入书架。</p></div>';
  }
  if (!books.length) { noBook(); return; }

  app.innerHTML =
    '<header class="bar">' +
      '<div class="brand"><span class="logo">书页</span><span class="sub">分享阅读</span></div>' +
      '<div class="tools">' +
        '<select id="book-pick" title="选择书本"></select>' +
        '<span id="doc-tools" class="tools"></span>' +
      '</div>' +
    '</header>' +
    '<main id="stage" class="stage"></main>' +
    '<footer id="foot" class="foot"></footer>';

  var pick = document.getElementById('book-pick');
  var tools = document.getElementById('doc-tools');
  var stage = document.getElementById('stage');
  var foot = document.getElementById('foot');
  var state = { index: 0, doc: null, page: 1, pages: 0, scale: 'fit', rawWidth: 0, renderToken: 0, loading: false };

  books.forEach(function (book, i) {
    var option = document.createElement('option');
    option.value = String(i);
    option.textContent = book.title;
    pick.appendChild(option);
  });
  pick.addEventListener('change', function () { openBook(Number(pick.value)); });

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
  function clearTools() { tools.innerHTML = ''; }
  function button(label, title, onClick) {
    var b = document.createElement('button');
    b.type = 'button';
    b.textContent = label;
    if (title) b.title = title;
    b.addEventListener('click', onClick);
    return b;
  }
  function disableDoc() {
    if (state.doc && state.doc.destroy) { try { state.doc.destroy(); } catch (e) {} }
    state.doc = null; state.pages = 0; state.page = 1; state.renderToken++;
  }

  function openBook(index) {
    disableDoc();
    state.index = index;
    state.page = 1; state.scale = 'fit'; state.rawWidth = 0; pdfWrap = null; pdfCanvas = null; pdfRendering = false; pdfPending = false;
    var book = books[index];
    clearTools(); foot.innerHTML = ''; stage.innerHTML = '';
    if (!book) return;
    document.title = book.title + ' · 书页分享';
    if (book.format === 'pdf') {
      openPdf(book);
    } else if (book.format === 'markdown') {
      openMarkup(book);
    } else {
      openText(book);
    }
  }

  function openPdf(book) {
    var token = state.renderToken;
    stage.innerHTML = '<div class="center"><div class="spinner"></div><p>正在打开 PDF…</p></div>';
    if (!window.pdfjsLib) {
      stage.innerHTML = '<div class="center"><p>当前分享文件缺少 PDF 阅读组件。</p></div>';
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
      state.doc = doc; state.pages = doc.numPages;
      tools.innerHTML = '';
      tools.appendChild(button('−', '缩小', function () { zoomBy(1 / 1.15); }));
      tools.appendChild(button('+', '放大', function () { zoomBy(1.15); }));
      tools.appendChild(button('适宽', '适合宽度', function () { fitWidth(); }));
      renderPdfPage();
    }).catch(function (err) {
      if (token !== state.renderToken) return;
      stage.innerHTML = '<div class="center"><p>无法打开这本 PDF：' + escapeHtml(err && err.message ? err.message : '未知错误') + '</p></div>';
    });
  }

  var pdfCanvas = null, pdfWrap = null, pdfRendering = false, pdfPending = false;
  function renderPdfPage() {
    if (!state.doc) return;
    if (pdfRendering) { pdfPending = true; return; }
    var token = state.renderToken;
    var pageNumber = Math.min(Math.max(1, state.page), state.pages);
    if (!pdfWrap) {
      stage.innerHTML = '';
      pdfWrap = document.createElement('div');
      pdfWrap.className = 'pages';
      pdfCanvas = document.createElement('canvas');
      pdfWrap.appendChild(pdfCanvas);
      stage.appendChild(pdfWrap);
    }
    pdfRendering = true;
    state.doc.getPage(pageNumber).then(function (page) {
      if (token !== state.renderToken) return;
      var viewport = page.getViewport({ scale: 1 });
      state.rawWidth = viewport.width;
      var available = Math.max(320, Math.min(stage.clientWidth - 32, 980));
      var ratio = window.devicePixelRatio || 1;
      var scale = state.scale === 'fit'
        ? available / viewport.width
        : state.scale;
      var scaled = page.getViewport({ scale: scale * ratio });
      pdfCanvas.width = Math.ceil(scaled.width);
      pdfCanvas.height = Math.ceil(scaled.height);
      pdfCanvas.style.width = Math.ceil(scaled.width / ratio) + 'px';
      pdfCanvas.style.height = Math.ceil(scaled.height / ratio) + 'px';
      var context = pdfCanvas.getContext('2d');
      return page.render({ canvasContext: context, viewport: scaled }).promise.then(function () {
        if (token !== state.renderToken) return;
        updateFoot();
      });
    }).catch(function () {
      if (token === state.renderToken) stage.innerHTML = '<div class="center"><p>这一页无法显示。</p></div>';
    }).then(function () {
      if (token !== state.renderToken) return;
      pdfRendering = false;
      if (pdfPending) { pdfPending = false; renderPdfPage(); }
    });
  }

  function fitWidth() { state.scale = 'fit'; renderPdfPage(); }
  function zoomBy(factor) {
    if (state.scale === 'fit') {
      var available = Math.max(320, Math.min(stage.clientWidth - 32, 980));
      state.scale = state.rawWidth ? available / state.rawWidth : 1;
    }
    state.scale = Math.min(4, Math.max(0.35, state.scale * factor));
    renderPdfPage();
  }

  function updateFoot() {
    if (books[state.index] && books[state.index].format === 'pdf') {
      foot.innerHTML = '';
      foot.appendChild(button('上一页', '上一页（←）', function () { turn(-1); }));
      var label = document.createElement('span');
      label.className = 'pageinfo';
      label.textContent = state.page + ' / ' + state.pages;
      foot.appendChild(label);
      foot.appendChild(button('下一页', '下一页（→）', function () { turn(1); }));
      var scale = document.createElement('span');
      scale.className = 'pageinfo small';
      scale.textContent = state.scale === 'fit' ? '适宽' : Math.round(state.scale * 100) + '%';
      foot.appendChild(scale);
    }
  }

  function openMarkup(book) {
    stage.innerHTML = '';
    foot.innerHTML = '';
    var article = document.createElement('article');
    article.className = 'prose';
    var html = typeof book.html === 'string' ? book.html : '';
    if (!html) html = '<pre>' + escapeHtml(book.source || '') + '</pre>';
    article.innerHTML = html;
    article.querySelectorAll('a[href]').forEach(function (a) {
      try {
        var url = new URL(a.getAttribute('href'), location.href);
        if (url.protocol !== 'http:' && url.protocol !== 'https:' && url.protocol !== 'mailto:') a.removeAttribute('href');
        else { a.target = '_blank'; a.rel = 'noopener noreferrer'; }
      } catch (e) { a.removeAttribute('href'); }
    });
    stage.appendChild(article);
    stage.scrollTop = 0;
    var info = document.createElement('div');
    info.className = 'center small';
    info.textContent = (book.chars || 0) + ' 字符';
    foot.appendChild(info);
    foot.appendChild(button('回到顶部', '', function () { stage.scrollTo({ top: 0, behavior: 'smooth' }); }));
  }

  function openText(book) {
    stage.innerHTML = '';
    foot.innerHTML = '';
    var article = document.createElement('article');
    article.className = 'prose plain';
    article.innerHTML = typeof book.html === 'string'
      ? book.html
      : '<pre>' + escapeHtml(previewText(book)) + '</pre>';
    stage.appendChild(article);
    stage.scrollTop = 0;
    var info = document.createElement('div');
    info.className = 'center small';
    info.textContent = (book.chars || 0) + ' 字符';
    foot.appendChild(info);
    foot.appendChild(button('回到顶部', '', function () { stage.scrollTo({ top: 0, behavior: 'smooth' }); }));
  }
  function previewText(book) {
    return book.source || '';
  }

  function turn(delta) {
    var book = books[state.index];
    if (!book || book.format !== 'pdf' || !state.pages) return;
    var next = Math.min(state.pages, Math.max(1, state.page + delta));
    if (next === state.page) return;
    state.page = next;
    renderPdfPage();
  }

  function escapeHtml(value) {
    return String(value).replace(/[&<>"']/g, function (ch) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch];
    });
  }

  document.addEventListener('keydown', function (event) {
    var book = books[state.index];
    if (!book || book.format !== 'pdf') return;
    if (event.key === 'ArrowRight' || event.key === 'PageDown' || event.key === ' ') {
      event.preventDefault(); turn(1);
    } else if (event.key === 'ArrowLeft' || event.key === 'PageUp') {
      event.preventDefault(); turn(-1);
    }
  });
  window.addEventListener('resize', function () {
    var book = books[state.index];
    if (book && book.format === 'pdf' && state.scale === 'fit') renderPdfPage();
  });

  openBook(0);
})();
