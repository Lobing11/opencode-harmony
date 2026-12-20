(function () {
  var md = null;
  var labels = { copy: 'Copy', copied: 'Copied', code: 'Code' };

  function initMd() {
    if (md) return md;
    if (!window.markdownit) return null;
    md = window.markdownit({
      html: false,
      linkify: true,
      breaks: true,
      typographer: false
    });
    return md;
  }

  function b64ToUtf8(b64) {
    var bin = atob(b64);
    var len = bin.length;
    var bytes = new Uint8Array(len);
    for (var i = 0; i < len; i++) {
      bytes[i] = bin.charCodeAt(i);
    }
    return new TextDecoder('utf-8').decode(bytes);
  }

  function postHeight() {
    var h = 0;
    var doc = document.documentElement;
    var body = document.body;
    if (doc && doc.scrollHeight) h = doc.scrollHeight;
    if (body && body.scrollHeight && body.scrollHeight > h) h = body.scrollHeight;
    h = Math.ceil(h || 0);
    try {
      if (window.mdBridge && typeof window.mdBridge.postHeight === 'function') {
        window.mdBridge.postHeight(h);
      }
    } catch (e) {
      // Best effort height reporting.
    }
    return h;
  }

  function decorateLinks(container) {
    var links = container.querySelectorAll('a');
    for (var i = 0; i < links.length; i++) {
      (function (a) {
        a.addEventListener('click', function (ev) {
          ev.preventDefault();
          var href = a.getAttribute('href') || '';
          try {
            if (window.mdBridge && typeof window.mdBridge.openLink === 'function') {
              window.mdBridge.openLink(href);
            }
          } catch (e) {
            // Ignored; links are best effort.
          }
        });
      })(links[i]);
    }
  }

  function decorateCodeBlocks(container) {
    var pres = container.querySelectorAll('pre');
    for (var i = 0; i < pres.length; i++) {
      (function (pre) {
        var code = pre.querySelector('code');
        var lang = labels.code;
        if (code) {
          var cls = code.className || '';
          var m = cls.match(/language-([A-Za-z0-9_+.-]+)/);
          if (m && m[1]) {
            lang = m[1];
          }
        }
        var wrapper = document.createElement('div');
        wrapper.className = 'code-block';
        var header = document.createElement('div');
        header.className = 'code-header';
        var langEl = document.createElement('span');
        langEl.className = 'code-lang';
        langEl.textContent = lang;
        var btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'code-copy';
        btn.textContent = labels.copy;
        btn.addEventListener('click', function () {
          var text = code ? (code.textContent || '') : '';
          try {
            if (window.mdBridge && typeof window.mdBridge.copyCode === 'function') {
              window.mdBridge.copyCode(text);
            }
          } catch (e) {
            // Ignored; clipboard is best effort.
          }
          btn.textContent = labels.copied;
          setTimeout(function () {
            btn.textContent = labels.copy;
          }, 1200);
        });
        header.appendChild(langEl);
        header.appendChild(btn);
        var parent = pre.parentNode;
        if (parent) {
          parent.insertBefore(wrapper, pre);
          wrapper.appendChild(header);
          wrapper.appendChild(pre);
        }
      })(pres[i]);
    }
  }

  window.__md = {
    setLabels: function (b64) {
      try {
        var parsed = JSON.parse(b64ToUtf8(b64));
        if (parsed && typeof parsed.copy === 'string') labels.copy = parsed.copy;
        if (parsed && typeof parsed.copied === 'string') labels.copied = parsed.copied;
        if (parsed && typeof parsed.code === 'string') labels.code = parsed.code;
      } catch (e) {
        // Keep defaults.
      }
      return 'labels-ok';
    },
    render: function (b64) {
      var root = document.getElementById('content');
      if (!root) return 0;
      var text = '';
      try {
        text = b64ToUtf8(b64);
      } catch (e) {
        text = '';
      }
      var engine = initMd();
      if (!engine) {
        root.textContent = text;
        return postHeight();
      }
      try {
        root.innerHTML = engine.render(text);
      } catch (e) {
        root.textContent = text;
      }
      decorateCodeBlocks(root);
      decorateLinks(root);
      return postHeight();
    }
  };

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function () {
      postHeight();
    });
  } else {
    postHeight();
  }
  window.addEventListener('load', function () {
    postHeight();
  });
  window.addEventListener('resize', function () {
    postHeight();
  });
})();
