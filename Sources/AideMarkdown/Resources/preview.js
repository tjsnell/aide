// Aide markdown preview runtime: scroll sync, in-page anchors, incremental updates, copy buttons.
(function () {
  "use strict";
  var handlers = (window.webkit && window.webkit.messageHandlers) || {};
  var suppressReportUntil = 0;
  var lastReported = -1;

  function content() { return document.getElementById("aide-content") || document.body; }

  function lineElements() {
    var nodes = content().querySelectorAll("[data-line]");
    var list = [];
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      var line = parseInt(el.getAttribute("data-line"), 10);
      if (isNaN(line)) continue;
      // Skip elements that are not rendered (e.g. inside a closed <details>).
      if (el.offsetParent === null && el.tagName !== "BODY") continue;
      list.push({ line: line, el: el });
    }
    return list;
  }

  function docTop(el) { return el.getBoundingClientRect().top + window.scrollY; }

  // Scrolls so that source line `line` is at the top, interpolating between blocks.
  window.aideScrollToLine = function (line, animated) {
    var items = lineElements();
    if (!items.length) return;
    if (line <= 1) { programmaticScroll(0, animated); return; }
    var prev = null, next = null;
    for (var i = 0; i < items.length; i++) {
      if (items[i].line <= line) {
        if (!prev || items[i].line >= prev.line) prev = items[i];
      } else if (items[i].line > line) {
        if (!next || items[i].line < next.line) next = items[i];
      }
    }
    var y;
    if (!prev) {
      y = 0;
    } else {
      var prevTop = docTop(prev.el);
      if (next && next.line > prev.line) {
        var nextTop = docTop(next.el);
        var fraction = (line - prev.line) / (next.line - prev.line);
        y = prevTop + Math.max(0, nextTop - prevTop) * fraction;
      } else {
        var rect = prev.el.getBoundingClientRect();
        y = prevTop + Math.min(rect.height, (line - prev.line) * 20);
      }
    }
    programmaticScroll(Math.max(0, y - 8), animated);
  };

  window.aideScrollToAnchor = function (id) {
    if (!id) return false;
    var el = document.getElementById(id);
    if (!el) {
      try { el = document.getElementById(decodeURIComponent(id)); } catch (e) {}
    }
    if (!el) {
      var named = document.getElementsByName(id);
      el = named && named[0];
    }
    if (!el) return false;
    programmaticScroll(Math.max(0, docTop(el) - 8), true);
    el.classList.remove("aide-flash");
    void el.offsetWidth;
    el.classList.add("aide-flash");
    return true;
  };

  function programmaticScroll(y, animated) {
    suppressReportUntil = Date.now() + 250;
    window.scrollTo({ top: y, left: 0, behavior: animated ? "smooth" : "auto" });
  }

  // Replaces the rendered body without reloading, preserving the scroll position.
  window.aideReplaceContent = function (html) {
    var x = window.scrollX, y = window.scrollY;
    var openDetails = {};
    var details = content().querySelectorAll("details[data-line]");
    for (var i = 0; i < details.length; i++) openDetails[details[i].getAttribute("data-line")] = details[i].open;
    content().innerHTML = html;
    var fresh = content().querySelectorAll("details[data-line]");
    for (var j = 0; j < fresh.length; j++) {
      var key = fresh[j].getAttribute("data-line");
      if (key in openDetails) fresh[j].open = openDetails[key];
    }
    decorate();
    if (window.aideRenderMath) window.aideRenderMath(content());
    if (window.aideRenderDiagrams) window.aideRenderDiagrams(content());
    suppressReportUntil = Date.now() + 100;
    window.scrollTo(x, y);
  };

  // Reports the source line at the top of the viewport.
  function topLine() {
    var items = lineElements();
    if (!items.length) return 1;
    var best = null, after = null;
    for (var i = 0; i < items.length; i++) {
      var r = items[i].el.getBoundingClientRect();
      if (r.top <= 1) {
        if (!best || items[i].line >= best.item.line) best = { item: items[i], rect: r };
      } else if (!after || items[i].line < after.item.line) {
        after = { item: items[i], rect: r };
      }
    }
    if (!best) return 1;
    if (after && after.item.line > best.item.line) {
      var span = after.rect.top - best.rect.top;
      if (span > 0) {
        var fraction = Math.min(1, -best.rect.top / span);
        return best.item.line + Math.floor((after.item.line - best.item.line) * fraction);
      }
    }
    return best.item.line;
  }

  var scheduled = false;
  window.addEventListener("scroll", function () {
    if (!handlers.aideTopLine || scheduled) return;
    scheduled = true;
    window.requestAnimationFrame(function () {
      scheduled = false;
      if (Date.now() < suppressReportUntil) return;
      var line = topLine();
      if (line !== lastReported) {
        lastReported = line;
        handlers.aideTopLine.postMessage(line);
      }
    });
  }, { passive: true });

  // In-page anchors scroll locally (the <base> element would otherwise turn them into navigations).
  document.addEventListener("click", function (event) {
    var a = event.target.closest ? event.target.closest("a[href]") : null;
    if (!a) return;
    var href = a.getAttribute("href");
    if (href && href.charAt(0) === "#") {
      event.preventDefault();
      window.aideScrollToAnchor(href.slice(1));
    }
  });

  // Copy buttons on code blocks (only when the native side can receive them).
  function decorate() {
    if (!handlers.aideCopy) return;
    var blocks = content().querySelectorAll("pre > code");
    for (var i = 0; i < blocks.length; i++) {
      var pre = blocks[i].parentNode;
      if (pre.querySelector(".copy-button")) continue;
      var button = document.createElement("button");
      button.className = "copy-button";
      button.type = "button";
      button.textContent = "Copy";
      button.addEventListener("click", function (e) {
        var btn = e.currentTarget;
        var code = btn.parentNode.querySelector("code");
        handlers.aideCopy.postMessage(code ? code.textContent : "");
        btn.textContent = "Copied";
        btn.classList.add("copied");
        setTimeout(function () { btn.textContent = "Copy"; btn.classList.remove("copied"); }, 1200);
      });
      pre.appendChild(button);
    }
  }

  decorate();
})();
