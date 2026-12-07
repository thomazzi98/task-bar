import Foundation

/// The one page the remote view serves: HTML, CSS and a short script, all inline, loading nothing.
///
/// What the script shows came from a model or from people on a call, so it only ever puts it on the
/// page as text (`textContent`), never as markup, and the page's Content-Security-Policy allows no
/// script or style without this response's nonce. The page holds nothing of the meeting: it learns
/// the answers from the event stream, and works out its own addresses from where it was opened.
public enum RemotePage {
    public static func html(nonce: String) -> String {
        template.replacingOccurrences(of: "{{nonce}}", with: nonce)
    }

    private static let template = #"""
    <!doctype html>
    <html lang="en" class="dark s3">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="color-scheme" content="dark light">
    <meta name="referrer" content="no-referrer">
    <meta name="robots" content="noindex">
    <title>Answers</title>
    <style nonce="{{nonce}}">
    *{box-sizing:border-box}
    [hidden]{display:none!important}
    html{-webkit-text-size-adjust:100%}
    html.dark{--bg:#0b0d11;--fg:#f3f5f7;--dim:#97a1ac;--line:#272d36;--card:#151a22;--accent:#8cc2ff;--warn:#f2b04c;--ok:#4cc38a;color-scheme:dark}
    html.light{--bg:#fff;--fg:#14181d;--dim:#5b6570;--line:#d9dee4;--card:#f1f4f8;--accent:#0b5fc4;--warn:#8f5400;--ok:#14804f;color-scheme:light}
    html.s1{--fs:20px}html.s2{--fs:25px}html.s3{--fs:31px}html.s4{--fs:38px}html.s5{--fs:46px}
    body{margin:0;min-height:100vh;min-height:100dvh;display:flex;flex-direction:column;background:var(--bg);color:var(--fg);
      font:400 var(--fs)/1.38 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;
      padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)}
    header,nav{display:flex;align-items:center;gap:8px;padding:8px 14px;font-size:15px;line-height:1.2;color:var(--dim)}
    header{border-bottom:1px solid var(--line)}
    nav{border-top:1px solid var(--line);justify-content:center}
    .grow{flex:1}
    .dot{width:10px;height:10px;border-radius:50%;background:var(--dim);flex:none}
    .dot.on{background:var(--ok)}.dot.warn{background:var(--warn)}
    button{font-family:inherit;font-size:17px;font-weight:600;line-height:1;color:var(--fg);background:var(--card);border:1px solid var(--line);border-radius:10px;min-width:48px;min-height:44px;padding:0 14px}
    button:disabled{opacity:.35}
    button:active{background:var(--line)}
    main{flex:1;overflow:auto;padding:16px 16px 24px;-webkit-overflow-scrolling:touch}
    .empty{color:var(--dim);font-size:calc(var(--fs)*.7);margin:2em 0}
    .meta{display:flex;gap:10px;align-items:baseline;font-size:15px;letter-spacing:.06em;text-transform:uppercase;color:var(--dim);margin-bottom:10px}
    .kind{font-weight:700}
    .say .kind{color:var(--accent)}
    .asked{color:var(--dim);font-size:calc(var(--fs)*.62);border-left:3px solid var(--line);padding-left:10px;margin:0 0 .8em;white-space:pre-wrap;overflow-wrap:anywhere}
    .say .text{background:var(--card);border-left:6px solid var(--accent);border-radius:12px;padding:14px 16px}
    .head{margin:0;font-weight:600;font-size:calc(var(--fs)*1.12);white-space:pre-wrap;overflow-wrap:anywhere}
    .rest{margin-top:.5em;white-space:pre-wrap;overflow-wrap:anywhere}
    .rest:empty{display:none}
    .thinking .head{color:var(--dim);font-weight:400}
    .note{margin:.8em 0 0;font-size:calc(var(--fs)*.6);color:var(--dim)}
    .note.warn{color:var(--warn)}
    #pos{min-width:5.5em;text-align:center;font-variant-numeric:tabular-nums}
    .foot{margin:0;padding:8px 16px 12px;font-size:14px;line-height:1.35;color:var(--dim)}
    </style>
    </head>
    <body>
    <header>
    <span id="dot" class="dot warn"></span><span id="status" role="status">Connecting&#8230;</span>
    <span class="grow"></span>
    <button id="smaller" type="button" aria-label="Smaller text">A&#8722;</button>
    <button id="larger" type="button" aria-label="Larger text">A+</button>
    <button id="theme" type="button" aria-label="Switch between dark and light">&#9681;</button>
    </header>
    <main>
    <p id="empty" class="empty">No answers yet. They appear here as they are written.</p>
    <article id="card" hidden>
    <div class="meta"><span id="kind" class="kind"></span><span id="at"></span></div>
    <p id="asked" class="asked" hidden></p>
    <div class="text"><p id="head" class="head"></p><div id="rest" class="rest"></div></div>
    <p id="note" class="note" hidden></p>
    </article>
    </main>
    <nav id="pager" hidden>
    <button id="prev" type="button" aria-label="Earlier answer">&#8249;</button>
    <span id="pos"></span>
    <button id="next" type="button" aria-label="Later answer">&#8250;</button>
    <button id="latest" type="button">Latest</button>
    </nav>
    <p id="foot" class="foot" hidden></p>
    <script nonce="{{nonce}}">
    (function () {
      'use strict';
      var root = document.documentElement;
      function $(id) { return document.getElementById(id); }
      var base = location.pathname.replace(/\/+$/, '');
      var answers = [], index = -1, source = null, failures = 0, timer = null, ended = false, lastSeen = Date.now(), lock = null;
      var sizes = ['s1', 's2', 's3', 's4', 's5'], size = 2, dark = true;

      function look() { root.className = (dark ? 'dark ' : 'light ') + sizes[size]; }
      function status(text, state) { $('status').textContent = text; $('dot').className = 'dot' + (state ? ' ' + state : ''); }
      function find(id) { for (var i = 0; i < answers.length; i++) { if (answers[i].id === id) { return i; } } return -1; }

      function render() {
        var a = answers[index];
        $('empty').hidden = !!a;
        $('card').hidden = !a;
        $('pager').hidden = answers.length < 2;
        if (!a) { return; }
        var text = a.text || '';
        var cut = text.indexOf('\n');
        $('card').className = (a.spoken ? 'say ' : '') + a.state;
        $('kind').textContent = a.kind;
        $('at').textContent = a.at;
        $('asked').hidden = !a.asked;
        $('asked').textContent = a.asked || '';
        if (a.state === 'thinking' && !text) {
          $('head').textContent = a.activity || 'Thinking…';
          $('rest').textContent = '';
        } else {
          $('head').textContent = cut < 0 ? text : text.slice(0, cut);
          $('rest').textContent = cut < 0 ? '' : text.slice(cut + 1).replace(/^\n+/, '');
        }
        var note = a.failure || (a.state === 'interrupted' ? 'Stopped before it finished.' : '') || ((a.state === 'streaming' || a.state === 'thinking') && text ? a.activity : '') || a.notice || '';
        $('note').hidden = !note;
        $('note').textContent = note;
        $('note').className = 'note' + (a.failure ? ' warn' : '');
        $('pos').textContent = (index + 1) + ' of ' + answers.length;
        $('prev').disabled = index <= 0;
        $('next').disabled = index >= answers.length - 1;
        $('latest').hidden = index >= answers.length - 1;
      }

      function handle(name, fn) {
        source.addEventListener(name, function (e) {
          lastSeen = Date.now();
          var data;
          try { data = JSON.parse(e.data); } catch (err) { return; }
          fn(data);
        });
      }

      function connect() {
        if (ended) { return; }
        clearTimeout(timer);
        if (source) { source.close(); }
        source = new EventSource(base + '/events');
        lastSeen = Date.now();
        status('Connecting…', 'warn');
        handle('snapshot', function (d) {
          failures = 0;
          var keep = index >= 0 && index < answers.length - 1 ? answers[index].id : null;
          answers = d.answers || [];
          var at = keep ? find(keep) : -1;
          index = at >= 0 ? at : answers.length - 1;
          status('Live', 'on');
          render();
        });
        handle('answer', function (a) {
          var i = find(a.id);
          if (i < 0) { answers.push(a); index = answers.length - 1; } else { answers[i] = a; }
          render();
        });
        handle('delta', function (d) {
          var i = find(d.id);
          if (i < 0) { return; }
          var a = answers[i];
          if ((a.text || '').length !== d.from) { connect(); return; }
          a.text = (a.text || '') + d.text;
          if (i === index) { render(); }
        });
        handle('ping', function () {});
        handle('ended', function (d) {
          ended = true;
          source.close();
          status(d.message || 'Sharing stopped.', 'warn');
        });
        source.onerror = function () {
          if (ended) { return; }
          source.close();
          status('Reconnecting…', 'warn');
          retry();
        };
      }

      function retry() {
        failures++;
        var wait = Math.min(1000 * Math.pow(2, failures - 1), 8000);
        fetch(base + '/ping', { cache: 'no-store' }).then(function (r) {
          if (r.status === 404) {
            ended = true;
            status('This link no longer works. Scan the new code on the Mac.', 'warn');
          } else {
            timer = setTimeout(connect, wait);
          }
        }, function () { timer = setTimeout(connect, wait); });
      }

      function keepAwake() {
        if (!('wakeLock' in navigator)) {
          $('foot').hidden = false;
          $('foot').textContent = 'This browser will not keep the screen awake for a link like this one. If the screen dims, change your phone’s screen timeout while you use it.';
          return;
        }
        navigator.wakeLock.request('screen').then(function (l) {
          lock = l;
          l.addEventListener('release', function () { lock = null; });
        }, function () {});
      }

      $('smaller').addEventListener('click', function () { size = Math.max(size - 1, 0); look(); });
      $('larger').addEventListener('click', function () { size = Math.min(size + 1, sizes.length - 1); look(); });
      $('theme').addEventListener('click', function () { dark = !dark; look(); });
      $('prev').addEventListener('click', function () { if (index > 0) { index--; render(); } });
      $('next').addEventListener('click', function () { if (index < answers.length - 1) { index++; render(); } });
      $('latest').addEventListener('click', function () { index = answers.length - 1; render(); });

      document.addEventListener('visibilitychange', function () {
        if (document.visibilityState !== 'visible' || ended) { return; }
        if (!lock && 'wakeLock' in navigator) { keepAwake(); }
        connect();
      });
      setInterval(function () {
        if (!ended && source && Date.now() - lastSeen > 45000) { status('Reconnecting…', 'warn'); connect(); }
      }, 5000);

      look();
      keepAwake();
      connect();
    })();
    </script>
    </body>
    </html>
    """#
}
