import SwiftUI
import AppKit
import WebKit
import Combine

// MARK: - Serializable Bridge Payloads

struct AIChatWebMessagePayload: Codable, Equatable {
    let id: String
    let role: String // "user" | "assistant" | "systemSummary"
    let content: String
    let reasoningContent: String
    let isStreaming: Bool
    let isContextDivider: Bool
    let modelName: String?
    let effortLabel: String?
    let mentionNames: [String]
    let attachmentSummary: String?
    let executedActionsSummary: [String]
    let parsedDateBadge: String?
    let transactionId: String?
    let canUndoTransaction: Bool
}

// MARK: - Full-Spec GFM + Extended Markdown & Incremental Streaming JS Engine

/// Self-contained, zero-dependency, XSS-safe Markdown-to-HTML + incremental streaming DOM engine.
/// Exposed as a static JS constant so BOTH `WKWebView` (live UI) AND `JavaScriptCore` (`swift test`)
/// execute the exact same parser & renderer!
enum AIChatMarkdownEngine {
    static let markdownParserJS: String = ##"""
(function(global) {
  'use strict';

  function escHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function decodeBasicEntities(str) {
    if (!str || str.indexOf('&') === -1) return str;
    return str
      .replace(/&nbsp;/gi, ' ')
      .replace(/&mdash;/gi, '—')
      .replace(/&ndash;/gi, '–')
      .replace(/&hellip;/gi, '…')
      .replace(/&copy;/gi, '©')
      .replace(/&times;/gi, '×')
      .replace(/&divide;/gi, '÷')
      .replace(/&plusmn;/gi, '±')
      .replace(/&rarr;/gi, '→')
      .replace(/&larr;/gi, '←')
      .replace(/&harr;/gi, '↔')
      .replace(/&lt;/gi, '<')
      .replace(/&gt;/gi, '>')
      .replace(/&quot;/gi, '"')
      .replace(/&#39;|&apos;/gi, "'")
      .replace(/&amp;/gi, '&');
  }

  function sanitizeUrl(raw) {
    if (!raw) return '';
    var u = String(raw).trim();
    if (/^(javascript|vbscript|data\s*:\s*text\/html)/i.test(u)) return '';
    if (/^(https?:|mailto:|tel:|file:|#|\/)/i.test(u)) return u;
    if (/^data:image\/(png|jpeg|jpg|gif|webp|svg\+xml);base64,/i.test(u)) return u;
    if (/^[a-z0-9.-]+\.[a-z]{2,}(\/|$)/i.test(u)) return 'https://' + u;
    return '';
  }

  function sanitizeImageSrc(raw, opts) {
    if (!raw) return null;
    var u = String(raw).trim();
    if (!u || /^(javascript|vbscript|data\s*:\s*text\/html)/i.test(u)) return null;
    if (/^https?:\/\//i.test(u) || /^data:image\/(png|jpeg|jpg|gif|webp|svg\+xml);base64,/i.test(u)) {
      return { src: u, isLocal: false, rawPath: u };
    }
    if (opts && opts.allowLocalImages) {
      var localPath = u;
      if (/^file:\/\//i.test(localPath)) {
        try {
          localPath = decodeURIComponent(localPath.replace(/^file:\/\//i, ''));
        } catch (_) {
          localPath = localPath.replace(/^file:\/\//i, '');
        }
      }
      // Reject any unknown URI schemes (e.g. ftp:, custom:) while allowing POSIX & relative paths
      if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(localPath)) {
        return {
          src: 'looma-asset://local?path=' + encodeURIComponent(localPath),
          isLocal: true,
          rawPath: localPath
        };
      }
    }
    return null;
  }

  function slugifyHeading(text) {
    var clean = String(text || '')
      .replace(/[*_`~[\]()<>]/g, '')
      .trim()
      .toLowerCase()
      .replace(/\s+/g, '-')
      .replace(/[^\w\u4e00-\u9fff-]/g, '');
    return clean ? ('h-' + clean) : '';
  }

  function renderStandaloneFigure(alt, rawUrl, opts, widthAttr) {
    var info = sanitizeImageSrc(rawUrl, opts);
    if (!info) return null;
    var wStyle = (widthAttr && /^\d{2,4}(px|%)?$/.test(widthAttr)) ? (' style="max-width:' + (/^\d+$/.test(widthAttr) ? (widthAttr + 'px') : widthAttr) + '"') : '';
    var safeAlt = escHtml(alt || '');
    var imgTag = '<img class="md-img" src="' + escHtml(info.src) + '" alt="' + safeAlt + '"' + wStyle + ' loading="lazy">';
    if (info.isLocal) {
      var label = alt || info.rawPath.split('/').pop() || info.rawPath;
      return '<figure class="md-figure md-figure-local" data-local-path="' + escHtml(info.rawPath) + '">'
        + '<div class="md-figure-img-wrap">' + imgTag + '</div>'
        + '<figcaption class="md-figcaption">'
        + '<span class="md-fig-label">' + escHtml(label) + '</span>'
        + '<button class="md-mini-btn" data-action="open-local-image" data-path="' + escHtml(info.rawPath) + '" type="button">打开原图</button>'
        + '</figcaption></figure>';
    }
    if (alt) {
      return '<figure class="md-figure"><div class="md-figure-img-wrap">' + imgTag + '</div><figcaption class="md-figcaption"><span class="md-fig-label">' + safeAlt + '</span></figcaption></figure>';
    }
    return '<figure class="md-figure"><div class="md-figure-img-wrap">' + imgTag + '</div></figure>';
  }

  // ---------- Offline TeX Math Renderer (Zero CDN, crisp typography) ----------
  var TEX_SYMBOLS = {
    alpha:'α', beta:'β', gamma:'γ', delta:'δ', epsilon:'ε', varepsilon:'ε', zeta:'ζ',
    eta:'η', theta:'θ', vartheta:'ϑ', iota:'ι', kappa:'κ', lambda:'λ', mu:'μ', nu:'ν',
    xi:'ξ', pi:'π', rho:'ρ', sigma:'σ', tau:'τ', upsilon:'υ', phi:'φ', varphi:'φ',
    chi:'χ', psi:'ψ', omega:'ω',
    Gamma:'Γ', Delta:'Δ', Theta:'Θ', Lambda:'Λ', Xi:'Ξ', Pi:'Π', Sigma:'Σ',
    Upsilon:'Υ', Phi:'Φ', Psi:'Ψ', Omega:'Ω',
    infty:'∞', partial:'∂', nabla:'∇', forall:'∀', exists:'∃', empty:'∅', varnothing:'∅',
    in:'∈', notin:'∉', subset:'⊂', subseteq:'⊆', supset:'⊃', supseteq:'⊇',
    cup:'∪', cap:'∩', pm:'±', mp:'∓', times:'×', div:'÷', cdot:'·', circ:'∘',
    leq:'≤', le:'≤', geq:'≥', ge:'≥', neq:'≠', ne:'≠', approx:'≈', equiv:'≡', sim:'∼',
    propto:'∝', to:'→', rightarrow:'→', leftarrow:'←', Rightarrow:'⇒', Leftarrow:'⇐',
    Leftrightarrow:'⇔', iff:'⟺', mapsto:'↦', ldots:'…', cdots:'⋯', sum:'∑', prod:'∏',
    int:'∫', iint:'∬', oint:'∮', angle:'∠', perp:'⊥', parallel:'∥', degree:'°',
    therefore:'∴', because:'∵', land:'∧', lor:'∨', lnot:'¬', neg:'¬'
  };

  function readBracedGroup(src, pos) {
    while (pos < src.length && src[pos] === ' ') pos++;
    if (pos >= src.length) return { content: '', end: pos };
    if (src[pos] !== '{') {
      if (src[pos] === '\\') {
        var m = src.slice(pos).match(/^\\[a-zA-Z]+/);
        if (m) return { content: m[0], end: pos + m[0].length };
      }
      return { content: src[pos], end: pos + 1 };
    }
    var depth = 0, start = pos + 1, i = pos;
    for (; i < src.length; i++) {
      if (src[i] === '\\' && i + 1 < src.length) { i++; continue; }
      if (src[i] === '{') depth++;
      else if (src[i] === '}') {
        depth--;
        if (depth === 0) return { content: src.slice(start, i), end: i + 1 };
      }
    }
    return { content: src.slice(start), end: src.length };
  }

  function renderTexToHtml(tex) {
    var s = String(tex || '').trim();
    var out = '';
    var i = 0;
    while (i < s.length) {
      var ch = s[i];
      if (ch === '\\') {
        var rest = s.slice(i + 1);
        if (/^[\\,;:! ]/.test(rest)) {
          out += rest[0] === '\\' ? '<br>' : '&thinsp;';
          i += 2;
          continue;
        }
        var cmdMatch = rest.match(/^([a-zA-Z]+)/);
        if (cmdMatch) {
          var cmd = cmdMatch[1];
          i += 1 + cmd.length;
          if (cmd === 'frac' || cmd === 'dfrac' || cmd === 'tfrac') {
            var num = readBracedGroup(s, i); i = num.end;
            var den = readBracedGroup(s, i); i = den.end;
            out += '<span class="md-mfrac"><span class="md-mnum">' + renderTexToHtml(num.content) + '</span><span class="md-mden">' + renderTexToHtml(den.content) + '</span></span>';
            continue;
          }
          if (cmd === 'sqrt') {
            var body = readBracedGroup(s, i); i = body.end;
            out += '<span class="md-msqrt">√<span class="md-mrad">' + renderTexToHtml(body.content) + '</span></span>';
            continue;
          }
          if (cmd === 'text' || cmd === 'mathrm' || cmd === 'operatorname') {
            var t = readBracedGroup(s, i); i = t.end;
            out += '<span class="md-mtext">' + escHtml(t.content) + '</span>';
            continue;
          }
          if (cmd === 'mathbf' || cmd === 'boldsymbol' || cmd === 'textbf') {
            var b = readBracedGroup(s, i); i = b.end;
            out += '<strong>' + renderTexToHtml(b.content) + '</strong>';
            continue;
          }
          if (cmd === 'left' || cmd === 'right' || cmd === 'big' || cmd === 'Big' || cmd === 'limits') {
            continue;
          }
          if (TEX_SYMBOLS[cmd]) {
            out += '<span class="md-msym">' + TEX_SYMBOLS[cmd] + '</span>';
            continue;
          }
          out += '<span class="md-mfn">' + escHtml(cmd) + '</span>';
          continue;
        }
        if (i + 1 < s.length) {
          out += escHtml(s[i + 1]);
          i += 2;
          continue;
        }
      }
      if (ch === '^' || ch === '_') {
        var grp = readBracedGroup(s, i + 1);
        i = grp.end;
        var tag = ch === '^' ? 'sup' : 'sub';
        out += '<' + tag + '>' + renderTexToHtml(grp.content) + '</' + tag + '>';
        continue;
      }
      if (ch === '{' || ch === '}') { i++; continue; }
      out += escHtml(ch);
      i++;
    }
    return out;
  }

  // ---------- Lightweight Offline Syntax Highlighter ----------
  var KW_SETS = {
    swift: /\b(import|struct|class|enum|protocol|extension|func|var|let|if|else|guard|switch|case|default|for|while|repeat|in|return|throw|throws|rethrows|try|catch|do|async|await|actor|nonisolated|private|fileprivate|internal|public|open|static|final|override|mutating|weak|unowned|self|Self|super|nil|true|false|some|any|where|as|is|init|deinit|defer|typealias|associatedtype)\b/g,
    python: /\b(import|from|as|def|class|return|yield|if|elif|else|for|while|in|not|and|or|is|try|except|finally|raise|with|pass|break|continue|lambda|async|await|None|True|False|self|global|nonlocal|assert|del)\b/g,
    js: /\b(import|export|from|default|const|let|var|function|class|extends|new|return|if|else|switch|case|break|continue|for|while|do|in|of|try|catch|finally|throw|async|await|typeof|instanceof|void|delete|this|super|null|undefined|true|false|interface|type|enum|implements|readonly|private|public|protected)\b/g,
    bash: /\b(if|then|else|elif|fi|for|in|do|done|while|case|esac|function|return|local|export|unset|set|echo|printf|cd|pwd|ls|rm|cp|mv|mkdir|grep|awk|sed|curl|git|swift|python3|npm|npx|sudo)\b/g,
    sql: /\b(SELECT|FROM|WHERE|JOIN|LEFT|RIGHT|INNER|OUTER|ON|GROUP|BY|ORDER|ASC|DESC|LIMIT|OFFSET|INSERT|INTO|VALUES|UPDATE|SET|DELETE|CREATE|TABLE|ALTER|DROP|INDEX|PRIMARY|KEY|FOREIGN|REFERENCES|AS|AND|OR|NOT|NULL|IS|IN|LIKE|DISTINCT|COUNT|SUM|AVG|MAX|MIN|CASE|WHEN|THEN|ELSE|END|UNION|HAVING)\b/gi,
    rust: /\b(use|mod|pub|fn|let|mut|const|static|struct|enum|trait|impl|for|in|while|loop|if|else|match|return|break|continue|async|await|move|ref|self|Self|super|crate|where|as|type|unsafe|extern|true|false|Some|None|Ok|Err)\b/g,
    go: /\b(package|import|func|var|const|type|struct|interface|map|chan|go|defer|return|if|else|switch|case|default|for|range|break|continue|select|nil|true|false|make|new|len|cap|append)\b/g,
    c: /\b(include|define|ifdef|ifndef|endif|typedef|struct|enum|union|class|namespace|template|typename|public|private|protected|virtual|override|const|constexpr|static|extern|inline|auto|void|int|long|short|char|float|double|bool|unsigned|signed|size_t|if|else|switch|case|default|for|while|do|break|continue|return|new|delete|nullptr|NULL|true|false)\b/g
  };

  function highlightCode(code, lang) {
    var l = String(lang || '').toLowerCase().trim();
    if (l === 'diff' || l === 'patch') {
      return code.split('\n').map(function(line) {
        var e = escHtml(line);
        if (/^\+[^+]/.test(line) || line === '+') return '<span class="tok-diff-add">' + e + '</span>';
        if (/^-[^-]/.test(line) || line === '-') return '<span class="tok-diff-del">' + e + '</span>';
        if (/^@@/.test(line)) return '<span class="tok-meta">' + e + '</span>';
        return e;
      }).join('\n');
    }

    var escaped = escHtml(code);
    if (l === 'json' || l === 'jsonc') {
      return escaped.replace(/(&quot;(?:\\.|[^&]|&(?!quot;))*?&quot;)(\s*:)?|\b(true|false|null)\b|\b(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\b/g, function(m, str, colon, boolVal, num) {
        if (str) return colon ? '<span class="tok-prop">' + str + '</span>' + colon : '<span class="tok-str">' + str + '</span>';
        if (boolVal) return '<span class="tok-kw">' + boolVal + '</span>';
        if (num) return '<span class="tok-num">' + num + '</span>';
        return m;
      });
    }

    var kwKey = null;
    if (l === 'swift') kwKey = 'swift';
    else if (l === 'py' || l === 'python') kwKey = 'python';
    else if (l === 'js' || l === 'jsx' || l === 'ts' || l === 'tsx' || l === 'javascript' || l === 'typescript') kwKey = 'js';
    else if (l === 'sh' || l === 'bash' || l === 'zsh' || l === 'shell') kwKey = 'bash';
    else if (l === 'sql') kwKey = 'sql';
    else if (l === 'rs' || l === 'rust') kwKey = 'rust';
    else if (l === 'go' || l === 'golang') kwKey = 'go';
    else if (l === 'c' || l === 'cpp' || l === 'c++' || l === 'objc' || l === 'objective-c') kwKey = 'c';
    if (!kwKey) return escaped;

    // Tokenize comments & strings first so keywords inside them are never highlighted
    var tokens = [];
    var hashComment = (kwKey === 'python' || kwKey === 'bash');
    var tokenRe = hashComment
      ? /(#[^\n]*|&quot;(?:\\.|[^&]|&(?!quot;))*?&quot;|&#39;(?:\\.|[^&]|&(?!#39;))*?&#39;)/g
      : /(\/\/[^\n]*|\/\*[\s\S]*?\*\/|&quot;(?:\\.|[^&]|&(?!quot;))*?&quot;|&#39;(?:\\.|[^&]|&(?!#39;))*?&#39;|`(?:\\.|[^`])*?`)/g;

    var masked = escaped.replace(tokenRe, function(m) {
      var idx = tokens.length;
      var cls = (m.indexOf('//') === 0 || m.indexOf('/*') === 0 || m[0] === '#') ? 'tok-cmt' : 'tok-str';
      tokens.push('<span class="' + cls + '">' + m + '</span>');
      return '\u0000T' + idx + '\u0000';
    });

    masked = masked.replace(KW_SETS[kwKey], '<span class="tok-kw">$1</span>');
    masked = masked.replace(/\b(\d+(?:\.\d+)?)\b/g, '<span class="tok-num">$1</span>');
    masked = masked.replace(/\u0000T(\d+)\u0000/g, function(_, idx) { return tokens[Number(idx)]; });
    return masked;
  }

  // ---------- Safe HTML Table & <details> Sanitizer ----------
  function sanitizeSafeHtmlTable(rawHtml, isStreaming, ctx) {
    var html = String(rawHtml || '');
    // Strip dangerous blocks completely
    html = html.replace(/<(script|style|iframe|object|embed|form|input|textarea|button)[^>]*>[\s\S]*?<\/\1>/gi, '');
    html = html.replace(/<(script|style|iframe|object|embed|meta|link)[^>]*\/?>/gi, '');

    // Sanitize each tag: keep ONLY safe table & inline structure with safe attributes (colspan, rowspan, align)
    var allowedTags = {
      table:1, thead:1, tbody:1, tfoot:1, tr:1, th:1, td:1, caption:1, colgroup:1, col:1,
      br:1, strong:1, b:1, em:1, i:1, code:1, del:1, s:1, sup:1, sub:1, mark:1, kbd:1, span:1, p:1, ul:1, ol:1, li:1
    };

    var out = '';
    var lastIndex = 0;
    var tagRe = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)\b([^>]*)>/g;
    var match;
    while ((match = tagRe.exec(html)) !== null) {
      if (match.index > lastIndex) {
        var textChunk = html.slice(lastIndex, match.index);
        // Never emit <br> for inter-tag indentation/newlines between <tr>/<td>/<thead> tags!
        if (textChunk.trim().length > 0) {
          out += renderInline(textChunk.trim(), isStreaming, ctx);
        }
      }
      var isClose = match[1] === '/';
      var tagName = match[2].toLowerCase();
      var rawAttrs = match[3] || '';
      if (allowedTags[tagName]) {
        if (isClose) {
          out += '</' + tagName + '>';
        } else {
          var safeAttrs = '';
          if (tagName === 'th' || tagName === 'td') {
            var cs = rawAttrs.match(/\bcolspan\s*=\s*["']?(\d{1,2})["']?/i);
            var rs = rawAttrs.match(/\browspan\s*=\s*["']?(\d{1,2})["']?/i);
            var al = rawAttrs.match(/\balign\s*=\s*["']?(left|center|right)["']?/i);
            if (cs) safeAttrs += ' colspan="' + cs[1] + '"';
            if (rs) safeAttrs += ' rowspan="' + rs[1] + '"';
            if (al) safeAttrs += ' style="text-align:' + al[1].toLowerCase() + '"';
          }
          out += '<' + tagName + safeAttrs + '>';
        }
      }
      lastIndex = tagRe.lastIndex;
    }
    if (lastIndex < html.length) {
      var tailChunk = html.slice(lastIndex);
      if (tailChunk.trim().length > 0) {
        out += renderInline(tailChunk.trim(), isStreaming, ctx);
      }
    }
    return '<div class="md-table-box"><div class="md-table-bar"><span class="md-table-label">表格</span><button class="md-mini-btn" data-action="copy-table" type="button">复制表格</button></div><div class="md-table-scroll">' + out + '</div></div>';
  }

  // ---------- Full-Spec CJK-Safe Inline Markdown Parser ----------
  function isWordChar(ch) {
    return ch ? /[A-Za-z0-9]/.test(ch) : false;
  }

  function normalizeCtx(ctxOrFootnotes) {
    if (!ctxOrFootnotes) return { footnotes: {}, opts: {}, taskIndex: 0 };
    if (ctxOrFootnotes.opts !== undefined && ctxOrFootnotes.footnotes !== undefined) return ctxOrFootnotes;
    return { footnotes: ctxOrFootnotes, opts: {}, taskIndex: 0 };
  }

  function renderInline(raw, isStreaming, ctxOrFootnotes) {
    if (!raw) return '';
    var ctx = normalizeCtx(ctxOrFootnotes);
    var footnotes = ctx.footnotes;
    var opts = ctx.opts;
    var s = String(raw);

    // Fast HTML normalization for safe inline tags & entities
    if (s.indexOf('<') !== -1) {
      s = s.replace(/<br\s*\/?>/gi, '\n');
      s = s.replace(/<(strong|b)>([\s\S]*?)<\/\1>/gi, '**$2**');
      s = s.replace(/<(em|i)>([\s\S]*?)<\/\1>/gi, '*$2*');
      s = s.replace(/<(del|s|strike)>([\s\S]*?)<\/\1>/gi, '~~$2~~');
      s = s.replace(/<code>([\s\S]*?)<\/code>/gi, '`$1`');
    }

    // Trim trailing unclosed syntax triggers while streaming so raw ** / ` don't flicker
    if (isStreaming) {
      if (s.endsWith('***') && (s.split('***').length - 1) % 2 === 1) s = s.slice(0, -3);
      else if (s.endsWith('**') && (s.split('**').length - 1) % 2 === 1) s = s.slice(0, -2);
      else if (s.endsWith('~~') && (s.split('~~').length - 1) % 2 === 1) s = s.slice(0, -2);
      else if (s.endsWith('==') && (s.split('==').length - 1) % 2 === 1) s = s.slice(0, -2);
      else if (s.endsWith('`') && (s.split('`').length - 1) % 2 === 1) s = s.slice(0, -1);
    }

    var out = '';
    var i = 0;
    var n = s.length;

    while (i < n) {
      var ch = s[i];

      // Newline inside paragraph / cell -> <br>
      if (ch === '\n') {
        out += '<br>';
        i++;
        continue;
      }

      // Backslash escape (\*, \_, \`, \[, \], \|, \\, \~, \$, \#)
      if (ch === '\\' && i + 1 < n) {
        var nextCh = s[i + 1];
        if ('*_`[]|\\~$#<>=-+!'.indexOf(nextCh) !== -1) {
          out += escHtml(nextCh);
          i += 2;
          continue;
        }
        // Inline LaTeX \(...\)
        if (nextCh === '(') {
          var closeM = s.indexOf('\\)', i + 2);
          if (closeM !== -1) {
            var texStr = s.slice(i + 2, closeM);
            out += '<span class="md-math-inline">' + renderTexToHtml(texStr) + '</span>';
            i = closeM + 2;
            continue;
          }
        }
      }

      // Safe inline HTML tags: <kbd>, <mark>, <sup>, <sub>, <img ...>, <https://...> autolink
      if (ch === '<') {
        var safeInline = s.slice(i).match(/^<(kbd|mark|sup|sub)>([\s\S]*?)<\/\1>/i);
        if (safeInline) {
          var tName = safeInline[1].toLowerCase();
          out += '<' + tName + '>' + renderInline(safeInline[2], false, ctx) + '</' + tName + '>';
          i += safeInline[0].length;
          continue;
        }
        var htmlImg = s.slice(i).match(/^<img\b([^>]*?)\/?>/i);
        if (htmlImg) {
          var attrs = htmlImg[1] || '';
          var srcM = attrs.match(/\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i);
          var altM = attrs.match(/\balt\s*=\s*(?:"([^"]*)"|'([^']*)')/i);
          var widM = attrs.match(/\bwidth\s*=\s*["']?(\d{2,4}(?:px|%)?)["']?/i);
          var rawImgSrc = srcM ? (srcM[1] || srcM[2] || srcM[3] || '') : '';
          var rawImgAlt = altM ? (altM[1] || altM[2] || '') : '';
          var imgInfo = sanitizeImageSrc(rawImgSrc, opts);
          if (imgInfo) {
            var imgWStyle = widM ? (' style="max-width:' + (/^\d+$/.test(widM[1]) ? (widM[1] + 'px') : widM[1]) + '"') : '';
            out += '<img class="md-img md-img-inline" src="' + escHtml(imgInfo.src) + '" alt="' + escHtml(rawImgAlt) + '"' + imgWStyle + ' loading="lazy">';
          } else if (rawImgAlt) {
            out += escHtml(rawImgAlt);
          }
          i += htmlImg[0].length;
          continue;
        }
        var autoLink = s.slice(i).match(/^<((?:https?:\/\/|mailto:)[^>\s]+)>/i);
        if (autoLink) {
          var cleanHref = sanitizeUrl(autoLink[1]);
          if (cleanHref) {
            out += '<a class="md-link" href="' + escHtml(cleanHref) + '">' + escHtml(autoLink[1]) + '</a>';
            i += autoLink[0].length;
            continue;
          }
        }
      }

      // 1. Inline code: ``...`` or `...`
      if (ch === '`') {
        var ticks = 0;
        while (i + ticks < n && s[i + ticks] === '`') ticks++;
        var delim = s.slice(i, i + ticks);
        var closeIdx = s.indexOf(delim, i + ticks);
        if (closeIdx !== -1) {
          var codeBody = s.slice(i + ticks, closeIdx);
          if (codeBody.length >= 2 && codeBody[0] === ' ' && codeBody[codeBody.length - 1] === ' ' && codeBody.trim().length > 0) {
            codeBody = codeBody.slice(1, -1);
          }
          out += '<code class="md-inline-code">' + escHtml(codeBody) + '</code>';
          i = closeIdx + ticks;
          continue;
        } else if (isStreaming && s.indexOf('\n', i + ticks) === -1) {
          var streamCode = s.slice(i + ticks);
          if (streamCode.length > 0) {
            out += '<code class="md-inline-code">' + escHtml(streamCode) + '</code>';
            i = n;
            continue;
          }
        }
      }

      // 2. Inline Math: $...$ (strictly avoids currency like `$100` or `$50 and $60`)
      if (ch === '$' && s[i + 1] !== '$' && s[i + 1] !== ' ' && i + 1 < n) {
        var endDollar = -1;
        for (var d = i + 1; d < n; d++) {
          if (s[d] === '\\' && d + 1 < n) { d++; continue; }
          if (s[d] === '\n') break;
          if (s[d] === '$') {
            if (s[d - 1] !== ' ' && s[d + 1] !== '$') { endDollar = d; }
            break;
          }
        }
        if (endDollar > i + 1) {
          var mathContent = s.slice(i + 1, endDollar);
          // Heuristic: skip plain currency numbers like "$100" when another "$" follows later in prose
          var looksLikeCurrency = /^\d[\d,.]*(\s+(?:USD|CNY|RMB|元|美元))?$/.test(mathContent.trim());
          if (!looksLikeCurrency) {
            out += '<span class="md-math-inline">' + renderTexToHtml(mathContent) + '</span>';
            i = endDollar + 1;
            continue;
          }
        }
      }

      // 3. Bold + Italic: ***...*** or ___...___
      if ((ch === '*' && s.slice(i, i + 3) === '***') || (ch === '_' && s.slice(i, i + 3) === '___')) {
        var d3 = s.slice(i, i + 3);
        var c3 = s.indexOf(d3, i + 3);
        if (c3 > i + 3 && s.slice(i + 3, c3).indexOf('\n') === -1) {
          out += '<strong><em>' + renderInline(s.slice(i + 3, c3), false, ctx) + '</em></strong>';
          i = c3 + 3;
          continue;
        }
      }

      // 4. Bold: **...** or __...__ (100% CJK & Chinese punctuation safe!)
      if ((ch === '*' && s.slice(i, i + 2) === '**') || (ch === '_' && s.slice(i, i + 2) === '__')) {
        var d2 = s.slice(i, i + 2);
        var c2 = s.indexOf(d2, i + 2);
        if (c2 > i + 2 && s.slice(i + 2, c2).indexOf('\n') === -1) {
          out += '<strong>' + renderInline(s.slice(i + 2, c2), false, ctx) + '</strong>';
          i = c2 + 2;
          continue;
        } else if (isStreaming && ch === '*' && s.indexOf('\n', i + 2) === -1 && i + 2 < n) {
          out += '<strong>' + renderInline(s.slice(i + 2), false, ctx) + '</strong>';
          i = n;
          continue;
        }
      }

      // 5. Strikethrough: ~~...~~
      if (ch === '~' && s.slice(i, i + 2) === '~~') {
        var cs = s.indexOf('~~', i + 2);
        if (cs > i + 2 && s.slice(i + 2, cs).indexOf('\n') === -1) {
          out += '<del>' + renderInline(s.slice(i + 2, cs), false, ctx) + '</del>';
          i = cs + 2;
          continue;
        }
      }

      // 6. Highlight: ==...==
      if (ch === '=' && s.slice(i, i + 2) === '==') {
        var cm = s.indexOf('==', i + 2);
        if (cm > i + 2 && s.slice(i + 2, cm).indexOf('\n') === -1) {
          out += '<mark>' + renderInline(s.slice(i + 2, cm), false, ctx) + '</mark>';
          i = cm + 2;
          continue;
        }
      }

      // 7. Italic: *...* or word-boundary _..._ (never breaks snake_case!)
      if (ch === '*' && s[i + 1] !== '*' && s[i + 1] !== ' ' && i + 1 < n) {
        var ci = s.indexOf('*', i + 1);
        if (ci > i + 1 && s[ci - 1] !== ' ' && s.slice(i + 1, ci).indexOf('\n') === -1) {
          out += '<em>' + renderInline(s.slice(i + 1, ci), false, ctx) + '</em>';
          i = ci + 1;
          continue;
        }
      } else if (ch === '_' && s[i + 1] !== '_' && !isWordChar(s[i - 1]) && s[i + 1] !== ' ' && i + 1 < n) {
        var cu = s.indexOf('_', i + 1);
        if (cu > i + 1 && !isWordChar(s[cu + 1]) && s[cu - 1] !== ' ' && s.slice(i + 1, cu).indexOf('\n') === -1) {
          out += '<em>' + renderInline(s.slice(i + 1, cu), false, ctx) + '</em>';
          i = cu + 1;
          continue;
        }
      }

      // 8. Superscript ^x^
      if (ch === '^' && s[i + 1] !== ' ' && i + 1 < n) {
        var csup = s.indexOf('^', i + 1);
        if (csup > i + 1 && csup - i <= 24 && !/\s/.test(s.slice(i + 1, csup))) {
          out += '<sup>' + escHtml(s.slice(i + 1, csup)) + '</sup>';
          i = csup + 1;
          continue;
        }
      }

      // 9. Image: ![alt](url)
      if (ch === '!' && s[i + 1] === '[') {
        var imgParsed = parseBracketLink(s, i + 1);
        if (imgParsed) {
          var imgObj = sanitizeImageSrc(imgParsed.url, opts);
          if (imgObj) {
            out += '<img class="md-img md-img-inline" src="' + escHtml(imgObj.src) + '" alt="' + escHtml(imgParsed.label) + '" loading="lazy">';
            i = imgParsed.end;
            continue;
          }
        }
      }

      // 10. Footnote ref [^id] OR Link [label](url "title")
      if (ch === '[') {
        var fnRef = s.slice(i).match(/^\[\^([^\s\]]+)\]/);
        if (fnRef && (!footnotes || footnotes[fnRef[1]] !== undefined)) {
          out += '<sup class="md-fn-ref" title="' + escHtml((footnotes && footnotes[fnRef[1]]) || '') + '">[' + escHtml(fnRef[1]) + ']</sup>';
          i += fnRef[0].length;
          continue;
        }
        var linkParsed = parseBracketLink(s, i);
        if (linkParsed) {
          var href = sanitizeUrl(linkParsed.url);
          if (href) {
            var titleAttr = linkParsed.title ? ' title="' + escHtml(linkParsed.title) + '"' : '';
            out += '<a class="md-link" href="' + escHtml(href) + '"' + titleAttr + '>' + renderInline(linkParsed.label, false, ctx) + '</a>';
            i = linkParsed.end;
            continue;
          } else if (/^(javascript|vbscript|data\s*:\s*text\/html)/i.test(String(linkParsed.url || '').trim())) {
            // Neutralize dangerous link schemes cleanly into safe plain text label
            out += renderInline(linkParsed.label, false, ctx);
            i = linkParsed.end;
            continue;
          }
        }
      }

      // 11. Bare autolink: https://... or http://...
      if (ch === 'h' && (s.slice(i, i + 8) === 'https://' || s.slice(i, i + 7) === 'http://')) {
        var urlM = s.slice(i).match(/^https?:\/\/[^\s<>()]+(?:\([^\s<>()]*\)[^\s<>()]*)*/);
        if (urlM) {
          var rawUrl = urlM[0].replace(/[.,;:!?。，；：！？]+$/, '');
          var safeU = sanitizeUrl(rawUrl);
          if (safeU) {
            out += '<a class="md-link" href="' + escHtml(safeU) + '">' + escHtml(rawUrl) + '</a>';
            i += rawUrl.length;
            continue;
          }
        }
      }

      // 12. HTML entity decoding
      if (ch === '&') {
        var entM = s.slice(i).match(/^&(#\d+|#x[0-9a-fA-F]+|[a-zA-Z]{2,8});/);
        if (entM) {
          out += escHtml(decodeBasicEntities(entM[0]));
          i += entM[0].length;
          continue;
        }
      }

      // Plain text fast-forward to next trigger char
      var start = i;
      i++;
      while (i < n) {
        var c = s[i];
        if (c === '\n' || c === '\\' || c === '<' || c === '`' || c === '$' ||
            c === '*' || c === '_' || c === '~' || c === '=' || c === '^' ||
            c === '!' || c === '[' || c === '&' || (c === 'h' && (s[i+4] === ':' || s[i+5] === ':'))) {
          break;
        }
        i++;
      }
      out += escHtml(s.slice(start, i));
    }

    return out;
  }

  function parseBracketLink(s, openBracketIdx) {
    var depth = 0;
    var closeBracket = -1;
    for (var i = openBracketIdx; i < s.length; i++) {
      if (s[i] === '\\' && i + 1 < s.length) { i++; continue; }
      if (s[i] === '\n') return null;
      if (s[i] === '[') depth++;
      else if (s[i] === ']') {
        depth--;
        if (depth === 0) { closeBracket = i; break; }
      }
    }
    if (closeBracket === -1 || s[closeBracket + 1] !== '(') return null;
    var pDepth = 1;
    var closeParen = -1;
    for (var j = closeBracket + 2; j < s.length; j++) {
      if (s[j] === '\\' && j + 1 < s.length) { j++; continue; }
      if (s[j] === '\n') return null;
      if (s[j] === '(') pDepth++;
      else if (s[j] === ')') {
        pDepth--;
        if (pDepth === 0) { closeParen = j; break; }
      }
    }
    if (closeParen === -1) return null;
    var label = s.slice(openBracketIdx + 1, closeBracket);
    var inside = s.slice(closeBracket + 2, closeParen).trim();
    var title = '';
    var titleMatch = inside.match(/^(\S+)\s+["']([^"']*)["']$/);
    var url = inside;
    if (titleMatch) {
      url = titleMatch[1];
      title = titleMatch[2];
    }
    if (url.startsWith('<') && url.endsWith('>')) url = url.slice(1, -1);
    return { label: label, url: url, title: title, end: closeParen + 1 };
  }

  // ---------- Block-Level Helpers (Tables, Lists, Fences, Headings, Quotes, Callouts) ----------

  function countIndent(line) {
    var n = 0;
    for (var i = 0; i < line.length; i++) {
      if (line[i] === ' ') n++;
      else if (line[i] === '\t') n += 2;
      else break;
    }
    return n;
  }

  function parseFenceOpen(trimmed) {
    var m = trimmed.match(/^(`{3,}|~{3,})\s*(.*)$/);
    if (!m) return null;
    var marker = m[1][0];
    var count = m[1].length;
    var lang = m[2].trim();
    if (marker === '`' && lang.indexOf('`') !== -1) return null;
    return { marker: marker, count: count, lang: lang.split(/\s+/)[0] || '' };
  }

  function isFenceClose(trimmed, marker, minCount) {
    if (trimmed.length < minCount) return false;
    for (var i = 0; i < trimmed.length; i++) {
      if (trimmed[i] !== marker) return false;
    }
    return true;
  }

  function isHorizontalRule(trimmed) {
    var compact = trimmed.replace(/\s+/g, '');
    if (compact.length < 3) return false;
    return /^(-{3,}|\*{3,}|_{3,}|—{3,})$/.test(compact);
  }

  function parseAtxHeading(trimmed) {
    var m = trimmed.match(/^(#{1,6})([\t ]+|$)(.*)$/);
    if (!m) {
      // Allow common CJK omission `##标题` / `###标题` for H2-H6 (never H1 `#hashtag`)
      var m2 = trimmed.match(/^(#{2,6})([^\s#].*)$/);
      if (!m2) return null;
      return cleanHeading(m2[1].length, m2[2]);
    }
    if (!m[3] || !m[3].trim()) return null;
    return cleanHeading(m[1].length, m[3]);
  }

  function cleanHeading(level, rawText) {
    var txt = rawText.trim().replace(/\s+#+\s*$/, '').trim();
    if (txt.startsWith('**') && txt.endsWith('**') && txt.length > 4) {
      var inner = txt.slice(2, -2);
      if (inner.indexOf('**') === -1) txt = inner;
    }
    return txt ? { level: level, text: txt } : null;
  }

  function hasTablePipe(str) {
    return str.indexOf('|') !== -1 || str.indexOf('｜') !== -1;
  }

  function normalizeTableLine(line) {
    return String(line || '').replace(/｜/g, '|');
  }

  function isTableSeparatorLine(line) {
    var t = normalizeTableLine(line).trim();
    if (!t || !/[-—─]/.test(t)) return false;
    // Must contain '|' (or normalized full-width '｜')
    if (t.indexOf('|') === -1) return false;
    var stripped = t.replace(/^\||\|$/g, '');
    var parts = stripped.split('|');
    if (parts.length === 0) return false;
    for (var i = 0; i < parts.length; i++) {
      var cell = parts[i].trim();
      if (!/^:?\s*[-—─]{1,}\s*:?$/.test(cell)) return false;
    }
    return true;
  }

  function splitTableRow(line) {
    var t = normalizeTableLine(line).trim();
    if (t.startsWith('|')) t = t.slice(1);
    if (t.endsWith('|') && !t.endsWith('\\|')) t = t.slice(0, -1);

    var cells = [];
    var cur = '';
    var openTickLen = 0;
    var bracketDepth = 0;
    var escaped = false;

    for (var i = 0; i < t.length; i++) {
      var ch = t[i];
      if (escaped) {
        cur += (ch === '|') ? '|' : ('\\' + ch);
        escaped = false;
        continue;
      }
      if (ch === '\\' && openTickLen === 0) {
        escaped = true;
        continue;
      }
      if (ch === '`') {
        var run = 0;
        while (i + run < t.length && t[i + run] === '`') run++;
        cur += t.slice(i, i + run);
        if (openTickLen === 0) openTickLen = run;
        else if (run === openTickLen) openTickLen = 0;
        i += run - 1;
        continue;
      }
      if (openTickLen === 0) {
        if (ch === '[') bracketDepth++;
        else if (ch === ']' && bracketDepth > 0) bracketDepth--;
        if (ch === '|' && bracketDepth === 0) {
          cells.push(cur.trim());
          cur = '';
          continue;
        }
      }
      cur += ch;
    }
    if (escaped) cur += '\\';
    cells.push(cur.trim());
    return cells;
  }

  function visualCellWeight(raw) {
    var stripped = String(raw || '').replace(/<br\s*\/?>/gi, '\n').replace(/[*_`~]/g, '');
    var maxLine = 0;
    var lines = stripped.split('\n');
    for (var k = 0; k < lines.length; k++) {
      var w = 0;
      var line = lines[k];
      for (var i = 0; i < line.length; i++) {
        w += line.charCodeAt(i) > 0x2E7F ? 1.85 : 1.0;
        if (w >= 42) break;
      }
      if (w > maxLine) maxLine = w;
    }
    return maxLine;
  }

  function renderPipeTable(headerLine, sepLine, rowLines, isStreaming, ctx) {
    var headers = splitTableRow(headerLine);
    var sepCells = splitTableRow(sepLine);
    var colCount = Math.max(headers.length, sepCells.length);
    for (var r = 0; r < rowLines.length; r++) {
      var rc = splitTableRow(rowLines[r]).length;
      if (rc > colCount) colCount = rc;
    }
    while (headers.length < colCount) headers.push('');

    var aligns = [];
    for (var c = 0; c < colCount; c++) {
      var spec = (sepCells[c] || '').trim();
      var left = spec.startsWith(':');
      var right = spec.endsWith(':');
      aligns.push(left && right ? 'center' : (right ? 'right' : 'left'));
    }

    var parsedRows = rowLines.map(function(line) {
      var cells = splitTableRow(line);
      while (cells.length < colCount) cells.push('');
      return cells;
    });

    // Compute smart min-widths per column so narrow tags stay compact and prose columns stay spacious
    var minWidths = [];
    for (var c2 = 0; c2 < colCount; c2++) {
      var maxW = visualCellWeight(headers[c2]);
      for (var r2 = 0; r2 < Math.min(parsedRows.length, 30); r2++) {
        var cw = visualCellWeight(parsedRows[r2][c2]);
        if (cw > maxW) maxW = cw;
      }
      var px = Math.round(Math.min(280, Math.max(58, maxW * 7.2 + 22)));
      minWidths.push(px);
    }

    var html = '<div class="md-table-box"><div class="md-table-bar"><span class="md-table-label">' + colCount + ' 列 × ' + parsedRows.length + ' 行</span><button class="md-mini-btn" data-action="copy-table" type="button">复制表格</button></div><div class="md-table-scroll"><table class="md-table"><thead><tr>';
    for (var hc = 0; hc < colCount; hc++) {
      html += '<th style="text-align:' + aligns[hc] + ';min-width:' + minWidths[hc] + 'px">' + renderInline(headers[hc], isStreaming, ctx) + '</th>';
    }
    html += '</tr></thead><tbody>';
    for (var ri = 0; ri < parsedRows.length; ri++) {
      var rowStreaming = isStreaming && (ri === parsedRows.length - 1);
      html += '<tr>';
      for (var ci = 0; ci < colCount; ci++) {
        html += '<td style="text-align:' + aligns[ci] + ';min-width:' + minWidths[ci] + 'px">' + renderInline(parsedRows[ri][ci], rowStreaming, ctx) + '</td>';
      }
      html += '</tr>';
    }
    html += '</tbody></table></div></div>';
    return html;
  }

  function isAsciiGridBorder(trimmed) {
    return /^(\+[-=]+){2,}\+$/.test(trimmed) || /^[┌├└][─┬┼┴]+[┐┤┘]$/.test(trimmed);
  }

  function parseListMarker(line) {
    var indent = countIndent(line);
    var rest = line.slice(line.search(/\S|$/)).trimEnd();
    var mTask = rest.match(/^([-*+])\s+\[([ xX])\](?:\s+(.*))?$/);
    if (mTask) {
      var taskBody = mTask[3] || '';
      return { indent: indent, ordered: false, task: true, checked: mTask[2].toLowerCase() === 'x', start: 1, text: taskBody, contentIndent: indent + mTask[0].length - taskBody.length };
    }
    var mUnord = rest.match(/^([-*+•·])\s+(.*)$/);
    if (mUnord) {
      return { indent: indent, ordered: false, task: false, checked: false, start: 1, text: mUnord[2], contentIndent: indent + 2 };
    }
    var mOrd = rest.match(/^(\d{1,4})([.)]\s+|、\s*)(.*)$/);
    if (mOrd) {
      return { indent: indent, ordered: true, task: false, checked: false, start: parseInt(mOrd[1], 10) || 1, text: mOrd[3], contentIndent: indent + mOrd[1].length + mOrd[2].length };
    }
    return null;
  }

  function isStructuralStart(lines, idx) {
    var line = lines[idx];
    var trimmed = line.trim();
    if (!trimmed) return false;
    if (parseFenceOpen(trimmed)) return true;
    if (trimmed.startsWith('$$') || trimmed.startsWith('\\[')) return true;
    if (/^<table\b/i.test(trimmed) || /^<details\b/i.test(trimmed)) return true;
    if (isAsciiGridBorder(trimmed)) return true;
    if (isHorizontalRule(trimmed)) return true;
    if (parseAtxHeading(trimmed)) return true;
    if (trimmed.startsWith('>')) return true;
    if (parseListMarker(line)) return true;
    if (hasTablePipe(trimmed) && idx + 1 < lines.length && isTableSeparatorLine(lines[idx + 1])) return true;
    return false;
  }

  // ---------- YAML Frontmatter Extractor (For Document Library Mode) ----------
  function extractFrontmatter(raw) {
    var normalized = String(raw || '').replace(/^\uFEFF/, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    if (!/^---[ \t]*\n/.test(normalized)) {
      return { frontmatter: [], body: normalized };
    }
    var lines = normalized.split('\n');
    var endLine = -1;
    var maxScan = Math.min(lines.length, 48);
    for (var i = 1; i < maxScan; i++) {
      var t = lines[i].trim();
      if (t === '---' || t === '...') {
        endLine = i;
        break;
      }
    }
    if (endLine <= 1) return { frontmatter: [], body: normalized };

    var entries = [];
    for (var j = 1; j < endLine; j++) {
      var row = lines[j].trim();
      if (!row || row.startsWith('#')) continue;
      var kv = row.match(/^([A-Za-z0-9_\-\u4e00-\u9fff]+)\s*:\s*(.*)$/);
      if (kv) {
        var val = kv[2].trim().replace(/^["']|["']$/g, '');
        entries.push({ key: kv[1], value: val });
      } else if (/^-\s+/.test(row) && entries.length > 0) {
        var itemVal = row.replace(/^-\s+/, '').trim().replace(/^["']|["']$/g, '');
        if (itemVal) {
          var prev = entries[entries.length - 1];
          prev.value = prev.value ? (prev.value + ', ' + itemVal) : itemVal;
        }
      }
    }
    if (entries.length === 0) return { frontmatter: [], body: normalized };
    return {
      frontmatter: entries.filter(function(e) { return e.value.length > 0; }),
      body: lines.slice(endLine + 1).join('\n')
    };
  }

  function renderFrontmatterCard(entries) {
    if (!entries || entries.length === 0) return '';
    var html = '<div class="md-frontmatter">';
    for (var i = 0; i < entries.length; i++) {
      html += '<span class="md-fm-chip"><span class="md-fm-key">' + escHtml(entries[i].key) + '</span><span class="md-fm-val">' + escHtml(entries[i].value) + '</span></span>';
    }
    html += '</div>';
    return html;
  }

  // ---------- Top-Level Block Splitter (Enables O(1) Incremental Streaming DOM Diff!) ----------
  function extractFootnotes(raw) {
    var footnotes = {};
    var kept = [];
    var lines = raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    var inFence = null;
    for (var i = 0; i < lines.length; i++) {
      var trim = lines[i].trim();
      if (inFence) {
        if (isFenceClose(trim, inFence.marker, inFence.count)) inFence = null;
        kept.push(lines[i]);
        continue;
      }
      var f = parseFenceOpen(trim);
      if (f) {
        inFence = f;
        kept.push(lines[i]);
        continue;
      }
      var fnDef = lines[i].match(/^\[\^([^\s\]]+)\]:\s*(.*)$/);
      if (fnDef) {
        var body = fnDef[2];
        while (i + 1 < lines.length && (/^(?:  |\t)/.test(lines[i + 1]) && lines[i + 1].trim() !== '')) {
          i++;
          body += '\n' + lines[i].trim();
        }
        footnotes[fnDef[1]] = body;
        continue;
      }
      kept.push(lines[i]);
    }
    return { body: kept.join('\n'), footnotes: footnotes };
  }

  function splitTopLevelBlocks(text) {
    var lines = text.split('\n');
    var blocks = [];
    var i = 0;
    var n = lines.length;

    while (i < n) {
      var line = lines[i];
      var trimmed = line.trim();
      if (!trimmed) { i++; continue; }

      // 1. Fenced code block
      var fence = parseFenceOpen(trimmed);
      if (fence) {
        var start = i;
        i++;
        while (i < n) {
          if (isFenceClose(lines[i].trim(), fence.marker, fence.count)) { i++; break; }
          i++;
        }
        blocks.push(lines.slice(start, i).join('\n'));
        continue;
      }

      // 2. Display math $$...$$ or \[...\]
      if (trimmed.startsWith('$$') || trimmed.startsWith('\\[')) {
        var isBracket = trimmed.startsWith('\\[');
        var closeTok = isBracket ? '\\]' : '$$';
        var mStart = i;
        var restFirst = trimmed.slice(2);
        if (restFirst.indexOf(closeTok) !== -1) {
          blocks.push(line);
          i++;
          continue;
        }
        i++;
        while (i < n) {
          var t = lines[i].trim();
          i++;
          if (t.indexOf(closeTok) !== -1) break;
        }
        blocks.push(lines.slice(mStart, i).join('\n'));
        continue;
      }

      // 3. Raw HTML <table>...</table>
      if (/^<table\b/i.test(trimmed)) {
        var tStart = i;
        while (i < n) {
          var hasEnd = /<\/table>/i.test(lines[i]);
          i++;
          if (hasEnd) break;
        }
        blocks.push(lines.slice(tStart, i).join('\n'));
        continue;
      }

      // 4. Collapsible <details>...</details>
      if (/^<details\b/i.test(trimmed)) {
        var dStart = i;
        while (i < n) {
          var hasDEnd = /<\/details>/i.test(lines[i]);
          i++;
          if (hasDEnd) break;
        }
        blocks.push(lines.slice(dStart, i).join('\n'));
        continue;
      }

      // 5. Markdown pipe table
      if (hasTablePipe(trimmed) && i + 1 < n && isTableSeparatorLine(lines[i + 1])) {
        var ptStart = i;
        i += 2;
        while (i < n) {
          var rt = lines[i].trim();
          if (!rt || !hasTablePipe(rt)) break;
          i++;
        }
        blocks.push(lines.slice(ptStart, i).join('\n'));
        continue;
      }

      // 6. ASCII / Box-drawing grid table
      if (isAsciiGridBorder(trimmed)) {
        var aStart = i;
        i++;
        while (i < n) {
          var at = lines[i].trim();
          if (!at || !(isAsciiGridBorder(at) || at.startsWith('|') || at.startsWith('│'))) break;
          i++;
        }
        blocks.push(lines.slice(aStart, i).join('\n'));
        continue;
      }

      // 7. Horizontal rule or ATX Heading
      if (isHorizontalRule(trimmed) || parseAtxHeading(trimmed)) {
        blocks.push(line);
        i++;
        continue;
      }

      // 8. Setext Heading (Title \n === or ---)
      if (i + 1 < n && /^\s*(=+|-{3,})\s*$/.test(lines[i + 1]) && !trimmed.startsWith('>') && !parseListMarker(line)) {
        blocks.push(line + '\n' + lines[i + 1]);
        i += 2;
        continue;
      }

      // 9. Blockquote (multi-line grouped)
      if (trimmed.startsWith('>')) {
        var qStart = i;
        while (i < n && lines[i].trim().startsWith('>')) i++;
        blocks.push(lines.slice(qStart, i).join('\n'));
        continue;
      }

      // 10. List block (supports nested lists, indented code blocks, multi-paragraph items!)
      if (parseListMarker(line)) {
        var lStart = i;
        var baseIndent = countIndent(line);
        var inListFence = null;
        i++;
        while (i < n) {
          var cur = lines[i];
          var ct = cur.trim();
          if (inListFence) {
            if (isFenceClose(ct, inListFence.marker, inListFence.count)) inListFence = null;
            i++;
            continue;
          }
          if (!ct) {
            // Keep blank line inside list ONLY if next non-blank line continues list or indented content
            var peek = i + 1;
            while (peek < n && !lines[peek].trim()) peek++;
            if (peek < n && (parseListMarker(lines[peek]) || countIndent(lines[peek]) >= baseIndent + 2)) {
              i++;
              continue;
            }
            break;
          }
          var lf = parseFenceOpen(ct);
          if (lf && countIndent(cur) >= baseIndent + 2) {
            inListFence = lf;
            i++;
            continue;
          }
          if (parseListMarker(cur) || countIndent(cur) >= baseIndent + 2) {
            i++;
            continue;
          }
          break;
        }
        blocks.push(lines.slice(lStart, i).join('\n'));
        continue;
      }

      // 11. Definition List (Term \n : Definition)
      if (i + 1 < n && /^:\s+/.test(lines[i + 1].trim())) {
        var dlStart = i;
        i++;
        while (i < n && (/^:\s+/.test(lines[i].trim()) || (lines[i].trim() && countIndent(lines[i]) >= 2))) i++;
        blocks.push(lines.slice(dlStart, i).join('\n'));
        continue;
      }

      // 12. Paragraph
      var pStart = i;
      i++;
      while (i < n) {
        var pt = lines[i].trim();
        if (!pt) break;
        if (isStructuralStart(lines, i)) break;
        // Stop before Setext underline of next heading
        if (i + 1 < n && /^\s*(=+|-{3,})\s*$/.test(lines[i + 1])) break;
        i++;
      }
      blocks.push(lines.slice(pStart, i).join('\n'));
    }

    return blocks;
  }

  // ---------- Block-to-HTML Renderer ----------
  function renderListBlock(lines, isStreaming, ctxOrFootnotes) {
    var ctx = normalizeCtx(ctxOrFootnotes);
    var items = [];
    var idx = 0;
    var rootMeta = parseListMarker(lines[0]);
    if (!rootMeta) return '<p>' + renderInline(lines.join('\n'), isStreaming, ctx) + '</p>';
    var baseIndent = rootMeta.indent;

    while (idx < lines.length) {
      var mk = parseListMarker(lines[idx]);
      if (mk && mk.indent <= baseIndent + 1) {
        var itemLines = [mk.text];
        var contentMinIndent = mk.contentIndent || (mk.indent + 2);
        idx++;
        while (idx < lines.length) {
          var nextLine = lines[idx];
          var nextTrim = nextLine.trim();
          if (!nextTrim) {
            itemLines.push('');
            idx++;
            continue;
          }
          var nextMk = parseListMarker(nextLine);
          if (nextMk && nextMk.indent <= baseIndent + 1) break;
          // Dedent child lines cleanly for recursive parsing!
          var dedented = stripLeadingSpaces(nextLine, contentMinIndent);
          itemLines.push(dedented);
          idx++;
        }
        while (itemLines.length > 0 && itemLines[itemLines.length - 1] === '') itemLines.pop();
        items.push({ meta: mk, body: itemLines.join('\n') });
      } else {
        idx++;
      }
    }

    var tag = rootMeta.ordered ? 'ol' : 'ul';
    var hasTaskItems = items.some(function(it) { return it.meta.task; });
    var cls = hasTaskItems ? 'md-list md-task-list' : 'md-list';
    var startAttr = (rootMeta.ordered && rootMeta.start !== 1) ? (' start="' + rootMeta.start + '"') : '';
    var html = '<' + tag + ' class="' + cls + '"' + startAttr + '>';

    for (var j = 0; j < items.length; j++) {
      var item = items[j];
      var itemStreaming = isStreaming && (j === items.length - 1);
      // Allocate taskIndex BEFORE recursing into nested sub-lists so indices match exact line order!
      var myTaskIdx = item.meta.task ? (ctx.taskIndex++) : -1;
      var subBlocks = splitTopLevelBlocks(item.body);
      var innerHtml = '';
      if (subBlocks.length === 1 && !isStructuralStart(subBlocks[0].split('\n'), 0)) {
        innerHtml = renderInline(subBlocks[0], itemStreaming, ctx);
      } else {
        innerHtml = subBlocks.map(function(sb, sbi) {
          return renderSingleBlock(sb, itemStreaming && sbi === subBlocks.length - 1, ctx);
        }).join('');
      }
      if (item.meta.task) {
        var chk = item.meta.checked ? ' checked' : '';
        var liCls = item.meta.checked ? ' class="md-task-item is-done"' : ' class="md-task-item"';
        var boxEl = ctx.opts.interactiveTasks
          ? ('<button type="button" class="md-checkbox md-checkbox-interactive' + chk + '" data-action="toggle-task" data-task-index="' + myTaskIdx + '" aria-checked="' + (item.meta.checked ? 'true' : 'false') + '" title="点击切换完成状态">' + (item.meta.checked ? '✓' : '') + '</button>')
          : ('<span class="md-checkbox' + chk + '">' + (item.meta.checked ? '✓' : '') + '</span>');
        html += '<li' + liCls + '>' + boxEl + '<div class="md-task-body">' + innerHtml + '</div></li>';
      } else {
        html += '<li>' + innerHtml + '</li>';
      }
    }
    html += '</' + tag + '>';
    return html;
  }

  function stripLeadingSpaces(line, maxSpaces) {
    var removed = 0, pos = 0;
    while (pos < line.length && removed < maxSpaces) {
      if (line[pos] === ' ') { removed++; pos++; }
      else if (line[pos] === '\t') { removed += 2; pos++; }
      else break;
    }
    return line.slice(pos);
  }

  function renderQuoteBlock(lines, isStreaming, ctxOrFootnotes) {
    var ctx = normalizeCtx(ctxOrFootnotes);
    var innerLines = lines.map(function(l) {
      return l.trim().replace(/^>\s?/, '');
    });

    // GitHub Admonition / Callout Alert: > [!NOTE], > [!TIP], > [!IMPORTANT], > [!WARNING], > [!CAUTION]
    var alertMatch = (innerLines[0] || '').trim().match(/^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]$/i);
    if (alertMatch) {
      var kind = alertMatch[1].toUpperCase();
      var labels = { NOTE: '说明', TIP: '建议', IMPORTANT: '重点', WARNING: '注意', CAUTION: '警告' };
      var icons = { NOTE: 'ℹ', TIP: '✦', IMPORTANT: '★', WARNING: '▲', CAUTION: '!' };
      var bodyText = innerLines.slice(1).join('\n').trim();
      var bodyHtml = bodyText ? renderMarkdownBody(bodyText, isStreaming, ctx) : '';
      return '<div class="md-callout md-callout-' + kind.toLowerCase() + '"><div class="md-callout-title"><span class="md-callout-icon">' + icons[kind] + '</span>' + labels[kind] + '</div><div class="md-callout-body">' + bodyHtml + '</div></div>';
    }

    var innerMd = innerLines.join('\n');
    return '<blockquote class="md-quote">' + renderMarkdownBody(innerMd, isStreaming, ctx) + '</blockquote>';
  }

  function renderSingleBlock(blockText, isStreaming, ctxOrFootnotes) {
    var ctx = normalizeCtx(ctxOrFootnotes);
    var lines = blockText.split('\n');
    var firstTrim = (lines[0] || '').trim();
    if (!firstTrim) return '';

    // 1. Fenced code block
    var fence = parseFenceOpen(firstTrim);
    if (fence) {
      var endIdx = lines.length;
      if (lines.length > 1 && isFenceClose(lines[lines.length - 1].trim(), fence.marker, fence.count)) {
        endIdx = lines.length - 1;
      }
      var codeText = lines.slice(1, endIdx).join('\n');
      if (isStreaming && !codeText.trim()) return '';
      var langLabel = fence.lang || 'code';
      return '<div class="md-code-box"><div class="md-code-head"><span class="md-code-lang">' + escHtml(langLabel) + '</span><button class="md-mini-btn" data-action="copy-code" type="button">复制代码</button></div><pre class="md-pre"><code class="md-code" data-raw-code="' + escHtml(codeText) + '">' + highlightCode(codeText, fence.lang) + '</code></pre></div>';
    }

    // 2. Display math $$...$$ or \[...\]
    if (firstTrim.startsWith('$$') || firstTrim.startsWith('\\[')) {
      var isBr = firstTrim.startsWith('\\[');
      var rawMath = blockText.trim();
      rawMath = isBr
        ? rawMath.replace(/^\\\[/, '').replace(/\\\]$/, '')
        : rawMath.replace(/^\$\$/, '').replace(/\$\$$/, '');
      return '<div class="md-math-block">' + renderTexToHtml(rawMath) + '</div>';
    }

    // 3. Sanitized raw HTML <table>
    if (/^<table\b/i.test(firstTrim)) {
      return sanitizeSafeHtmlTable(blockText, isStreaming, ctx);
    }

    // 4. Collapsible <details>
    if (/^<details\b/i.test(firstTrim)) {
      var sumM = blockText.match(/<summary[^>]*>([\s\S]*?)<\/summary>/i);
      var summaryTitle = sumM ? renderInline(sumM[1].trim(), false, ctx) : '展开详情';
      var innerDetails = blockText
        .replace(/^<details[^>]*>/i, '')
        .replace(/<\/details>\s*$/i, '')
        .replace(/<summary[^>]*>[\s\S]*?<\/summary>/i, '')
        .trim();
      var isOpen = /\bopen\b/i.test(firstTrim) ? ' open' : '';
      return '<details class="md-details"' + isOpen + '><summary>' + summaryTitle + '</summary><div class="md-details-body">' + renderMarkdownBody(innerDetails, isStreaming, ctx) + '</div></details>';
    }

    // 5. Pipe table (supports standard, borderless, aligned, and CJK full-width pipe tables)
    if (lines.length >= 2 && hasTablePipe(firstTrim) && isTableSeparatorLine(lines[1])) {
      var dataRows = lines.slice(2).filter(function(l) {
        var t = l.trim();
        return t && !isTableSeparatorLine(t);
      });
      return renderPipeTable(lines[0], lines[1], dataRows, isStreaming, ctx);
    }

    // 6. ASCII / Box-drawing grid table
    if (isAsciiGridBorder(firstTrim)) {
      return '<div class="md-code-box"><div class="md-code-head"><span class="md-code-lang">ASCII 表格</span><button class="md-mini-btn" data-action="copy-code" type="button">复制</button></div><pre class="md-pre"><code class="md-code" data-raw-code="' + escHtml(blockText) + '">' + escHtml(blockText) + '</code></pre></div>';
    }

    // 7. Horizontal rule
    if (lines.length === 1 && isHorizontalRule(firstTrim)) {
      return '<hr class="md-hr">';
    }

    // 8. ATX Heading
    if (lines.length === 1) {
      var h = parseAtxHeading(firstTrim);
      if (h) {
        var hid = ctx.opts.headingIds ? slugifyHeading(h.text) : '';
        var idAttr = hid ? (' id="' + escHtml(hid) + '"') : '';
        return '<h' + h.level + ' class="md-h md-h' + h.level + '"' + idAttr + '>' + renderInline(h.text, isStreaming, ctx) + '</h' + h.level + '>';
      }
    }

    // 9. Setext Heading
    if (lines.length === 2 && /^\s*(=+|-{3,})\s*$/.test(lines[1])) {
      var sLevel = lines[1].trim()[0] === '=' ? 1 : 2;
      var shid = ctx.opts.headingIds ? slugifyHeading(firstTrim) : '';
      var sIdAttr = shid ? (' id="' + escHtml(shid) + '"') : '';
      return '<h' + sLevel + ' class="md-h md-h' + sLevel + '"' + sIdAttr + '>' + renderInline(firstTrim, isStreaming, ctx) + '</h' + sLevel + '>';
    }

    // 10. Blockquote / GitHub Callout
    if (firstTrim.startsWith('>')) {
      return renderQuoteBlock(lines, isStreaming, ctx);
    }

    // 11. List (ordered, unordered, task, nested)
    if (parseListMarker(lines[0])) {
      return renderListBlock(lines, isStreaming, ctx);
    }

    // 12. Definition List
    if (lines.length >= 2 && /^:\s+/.test(lines[1].trim())) {
      var dlHtml = '<dl class="md-dl"><dt>' + renderInline(firstTrim, isStreaming, ctx) + '</dt>';
      for (var d = 1; d < lines.length; d++) {
        var dt = lines[d].trim().replace(/^:\s+/, '');
        if (dt) dlHtml += '<dd>' + renderInline(dt, isStreaming, ctx) + '</dd>';
      }
      dlHtml += '</dl>';
      return dlHtml;
    }

    // 13. Standalone Image Figure (![alt](url) or <img ...>)
    if (lines.length === 1) {
      if (firstTrim.startsWith('![')) {
        var soloImg = parseBracketLink(firstTrim, 1);
        if (soloImg && soloImg.end === firstTrim.length) {
          var figHtml = renderStandaloneFigure(soloImg.label, soloImg.url, ctx.opts, null);
          if (figHtml) return figHtml;
        }
      } else if (/^<img\b[^>]*\/?>$/i.test(firstTrim)) {
        var sSrc = firstTrim.match(/\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i);
        var sAlt = firstTrim.match(/\balt\s*=\s*(?:"([^"]*)"|'([^']*)')/i);
        var sWid = firstTrim.match(/\bwidth\s*=\s*["']?(\d{2,4}(?:px|%)?)["']?/i);
        var rawSoloSrc = sSrc ? (sSrc[1] || sSrc[2] || sSrc[3] || '') : '';
        var rawSoloAlt = sAlt ? (sAlt[1] || sAlt[2] || '') : '';
        var figHtml2 = renderStandaloneFigure(rawSoloAlt, rawSoloSrc, ctx.opts, sWid ? sWid[1] : null);
        if (figHtml2) return figHtml2;
      }
    }

    // 14. Paragraph
    return '<p class="md-p">' + renderInline(blockText, isStreaming, ctx) + '</p>';
  }

  function renderMarkdownBody(mdText, isStreaming, ctxOrFootnotes) {
    var ctx = normalizeCtx(ctxOrFootnotes);
    var blocks = splitTopLevelBlocks(mdText);
    var parts = [];
    for (var i = 0; i < blocks.length; i++) {
      parts.push(renderSingleBlock(blocks[i], isStreaming && i === blocks.length - 1, ctx));
    }
    return parts.join('');
  }

  function renderMarkdown(raw, isStreaming, opts) {
    var options = opts || {};
    var source = String(raw || '');
    var fmHtml = '';
    if (options.parseFrontmatter) {
      var fmRes = extractFrontmatter(source);
      fmHtml = renderFrontmatterCard(fmRes.frontmatter);
      source = fmRes.body;
    }
    var extracted = extractFootnotes(source);
    var ctx = { footnotes: extracted.footnotes, opts: options, taskIndex: 0 };
    var html = fmHtml + renderMarkdownBody(extracted.body, !!isStreaming, ctx);
    var fnKeys = Object.keys(extracted.footnotes);
    if (fnKeys.length > 0) {
      html += '<section class="md-footnotes"><ol>';
      for (var i = 0; i < fnKeys.length; i++) {
        var k = fnKeys[i];
        html += '<li><span class="md-fn-key">[' + escHtml(k) + ']</span> ' + renderInline(extracted.footnotes[k], false, ctx) + '</li>';
      }
      html += '</ol></section>';
    }
    return html;
  }

  global.LoomaMarkdown = {
    renderMarkdown: renderMarkdown,
    splitTopLevelBlocks: splitTopLevelBlocks,
    renderSingleBlock: renderSingleBlock,
    extractFootnotes: extractFootnotes,
    extractFrontmatter: extractFrontmatter,
    renderFrontmatterCard: renderFrontmatterCard,
    escHtml: escHtml
  };
})(typeof window !== 'undefined' ? window : globalThis);
"""##

    static func buildShellHTML() -> String {
        ##"""
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
        :root {
          --accent: #7C3AED;
          --accent-soft: rgba(124, 58, 237, 0.13);
          --accent-border: rgba(124, 58, 237, 0.28);
          --ink-primary: #1C1917;
          --ink-secondary: #57534E;
          --ink-tertiary: #8C857D;
          --bubble-bg: rgba(255, 255, 255, 0.62);
          --bubble-border: rgba(255, 255, 255, 0.68);
          --user-bg: #1C1917;
          --user-ink: #FFFFFF;
          --surface-muted: rgba(243, 244, 246, 0.82);
          --code-bg: rgba(250, 250, 252, 0.88);
          --code-head: rgba(241, 245, 249, 0.90);
          --border-subtle: rgba(15, 23, 42, 0.11);
          --row-alt: rgba(15, 23, 42, 0.028);
          --row-hover: rgba(124, 58, 237, 0.06);
          --chip-bg: rgba(255, 255, 255, 0.72);
          --sage: #059669;
          --sage-soft: rgba(16, 185, 129, 0.14);
          --amber: #D97706;
          --amber-soft: rgba(245, 158, 11, 0.15);
          --danger: #DC2626;
          --tok-kw: #7C3AED;
          --tok-str: #059669;
          --tok-cmt: #94A3B8;
          --tok-num: #D97706;
          --tok-prop: #2563EB;
          --scrollbar-thumb: rgba(100, 116, 139, 0.30);
        }
        html.dark {
          --ink-primary: #F8FAFC;
          --ink-secondary: #CBD5E1;
          --ink-tertiary: #94A3B8;
          --bubble-bg: rgba(255, 255, 255, 0.072);
          --bubble-border: rgba(255, 255, 255, 0.12);
          --user-bg: #F4F3EE;
          --user-ink: #111216;
          --surface-muted: rgba(255, 255, 255, 0.08);
          --code-bg: rgba(0, 0, 0, 0.34);
          --code-head: rgba(255, 255, 255, 0.085);
          --border-subtle: rgba(255, 255, 255, 0.13);
          --row-alt: rgba(255, 255, 255, 0.036);
          --row-hover: rgba(255, 255, 255, 0.07);
          --chip-bg: rgba(255, 255, 255, 0.10);
          --sage: #34D399;
          --sage-soft: rgba(16, 185, 129, 0.22);
          --amber: #FBBF24;
          --amber-soft: rgba(245, 158, 11, 0.22);
          --danger: #F87171;
          --tok-kw: #C084FC;
          --tok-str: #34D399;
          --tok-cmt: #64748B;
          --tok-num: #FBBF24;
          --tok-prop: #60A5FA;
          --scrollbar-thumb: rgba(148, 163, 184, 0.32);
        }
        * { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          width: 100%;
          height: 100%;
          background: transparent !important;
          color: var(--ink-primary);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
          font-size: 12.6px;
          line-height: 1.62;
          -webkit-font-smoothing: antialiased;
          overflow: hidden;
        }
        #scroller {
          width: 100%;
          height: 100%;
          overflow-y: auto;
          overflow-x: hidden;
          padding: 13px 14px 16px 14px;
          overscroll-behavior: contain;
        }
        #scroller::-webkit-scrollbar, .md-table-scroll::-webkit-scrollbar, .md-pre::-webkit-scrollbar {
          width: 6px;
          height: 6px;
        }
        #scroller::-webkit-scrollbar-thumb, .md-table-scroll::-webkit-scrollbar-thumb, .md-pre::-webkit-scrollbar-thumb {
          background: var(--scrollbar-thumb);
          border-radius: 999px;
        }
        #scroller::-webkit-scrollbar-track, .md-table-scroll::-webkit-scrollbar-track, .md-pre::-webkit-scrollbar-track {
          background: transparent;
        }
        #messages {
          display: flex;
          flex-direction: column;
          gap: 11px;
        }

        /* Context Divider & Expandable Compaction Summary Card */
        .msg-divider {
          display: flex;
          align-items: center;
          gap: 8px;
          color: var(--ink-tertiary);
          font-size: 10.5px;
          margin: 2px 0;
        }
        .msg-divider::before, .msg-divider::after {
          content: "";
          flex: 1;
          height: 1px;
          background: var(--border-subtle);
        }
        .msg-compact-card {
          margin: 4px 0;
          border-radius: 10px;
          border: 1px solid rgba(16, 185, 129, 0.28);
          background: rgba(16, 185, 129, 0.08);
          overflow: hidden;
        }
        html.dark .msg-compact-card {
          border-color: rgba(16, 185, 129, 0.34);
          background: rgba(16, 185, 129, 0.11);
        }
        .msg-compact-card > summary {
          list-style: none;
          cursor: pointer;
          display: flex;
          align-items: center;
          gap: 7px;
          padding: 7px 11px;
          font-size: 11px;
          color: var(--ink-secondary);
          user-select: none;
        }
        .msg-compact-card > summary::-webkit-details-marker {
          display: none;
        }
        .compact-badge {
          flex-shrink: 0;
          font-size: 10px;
          font-weight: 700;
          color: #059669;
          background: rgba(16, 185, 129, 0.16);
          padding: 2px 6.5px;
          border-radius: 999px;
        }
        html.dark .compact-badge {
          color: #34D399;
          background: rgba(16, 185, 129, 0.24);
        }
        .compact-headline {
          flex: 1;
          min-width: 0;
          overflow: hidden;
          text-overflow: ellipsis;
          white-space: nowrap;
          font-weight: 500;
        }
        .compact-chevron {
          flex-shrink: 0;
          font-size: 10px;
          color: var(--ink-tertiary);
          transition: transform 0.18s ease;
        }
        .msg-compact-card[open] .compact-chevron {
          transform: rotate(180deg);
        }
        .compact-body {
          padding: 8px 12px 10px;
          border-top: 1px solid rgba(16, 185, 129, 0.18);
          font-size: 11.5px;
          line-height: 1.55;
          color: var(--ink-secondary);
        }

        /* User Bubble */
        .msg-user-wrap {
          display: flex;
          flex-direction: column;
          align-items: flex-end;
          gap: 4px;
          padding-left: 52px;
        }
        .msg-chips {
          display: flex;
          flex-wrap: wrap;
          justify-content: flex-end;
          gap: 5px;
        }
        .msg-chip {
          font-size: 10px;
          font-weight: 600;
          padding: 2px 7px;
          border-radius: 999px;
          background: var(--accent-soft);
          color: var(--accent);
        }
        .msg-user-bubble {
          background: var(--user-bg);
          color: var(--user-ink);
          padding: 8px 12px;
          border-radius: 13px;
          font-size: 12.6px;
          line-height: 1.52;
          white-space: pre-wrap;
          word-break: break-word;
          user-select: text;
          -webkit-user-select: text;
        }

        /* Assistant Bubble */
        .msg-ai-card {
          background: var(--bubble-bg);
          border: 1px solid var(--bubble-border);
          border-radius: 13px;
          padding: 12px;
          display: flex;
          flex-direction: column;
          gap: 8px;
          user-select: text;
          -webkit-user-select: text;
        }

        /* Thinking Accordion */
        .think-box {
          background: var(--accent-soft);
          border: 1px solid var(--accent-border);
          border-radius: 9px;
          padding: 7px 10px;
        }
        .think-toggle {
          all: unset;
          display: flex;
          align-items: center;
          justify-content: space-between;
          width: 100%;
          cursor: pointer;
          color: var(--accent);
          font-size: 11px;
          font-weight: 600;
          user-select: none;
          -webkit-user-select: none;
        }
        .think-body {
          margin-top: 6px;
          font-size: 11.5px;
          line-height: 1.56;
          color: var(--ink-secondary);
          white-space: pre-wrap;
          word-break: break-word;
          max-height: 220px;
          overflow-y: auto;
        }
        .think-box.collapsed .think-body { display: none; }

        /* Status / Streaming Pulse */
        .stream-wait {
          display: flex;
          align-items: center;
          gap: 7px;
          color: var(--ink-secondary);
          font-size: 12px;
        }
        .spinner {
          width: 12px;
          height: 12px;
          border: 1.8px solid var(--accent-border);
          border-top-color: var(--accent);
          border-radius: 50%;
          animation: spin 0.75s linear infinite;
        }
        @keyframes spin { to { transform: rotate(360deg); } }
        .stream-footer {
          display: inline-flex;
          align-items: center;
          gap: 6px;
          font-size: 10px;
          font-weight: 600;
          color: var(--accent);
          opacity: 0.9;
          margin-top: 2px;
          user-select: none;
          -webkit-user-select: none;
        }
        .pulse-dot {
          width: 6.5px;
          height: 6.5px;
          border-radius: 50%;
          background: var(--accent);
          animation: pulseDot 1.1s ease-in-out infinite;
        }
        @keyframes pulseDot {
          0%, 100% { transform: scale(0.75); opacity: 0.4; }
          50% { transform: scale(1.12); opacity: 1; }
        }

        /* Markdown Content Root */
        .md-body {
          display: flex;
          flex-direction: column;
          gap: 7px;
          word-break: break-word;
          overflow-wrap: anywhere;
        }
        .md-p { margin: 0; }
        .md-h {
          margin: 4px 0 1px 0;
          font-weight: 700;
          line-height: 1.38;
          color: var(--ink-primary);
        }
        .md-body > .md-h:first-child { margin-top: 0; }
        .md-h1 { font-size: 16px; padding-bottom: 4px; border-bottom: 1px solid var(--border-subtle); }
        .md-h2 { font-size: 14.4px; margin-top: 6px; }
        .md-h3 { font-size: 13.2px; }
        .md-h4, .md-h5, .md-h6 { font-size: 12.6px; color: var(--ink-secondary); }
        .md-hr {
          border: none;
          border-top: 1px solid var(--border-subtle);
          margin: 4px 0;
        }
        .md-inline-code {
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 11.4px;
          padding: 1px 5px;
          border-radius: 5px;
          background: var(--accent-soft);
          color: var(--accent);
          word-break: break-word;
        }
        html.dark .md-inline-code {
          background: rgba(255, 255, 255, 0.11);
          color: #E2E8F0;
        }
        .md-link {
          color: var(--accent);
          text-decoration: underline;
          text-decoration-color: var(--accent-border);
          text-underline-offset: 2px;
          cursor: pointer;
        }
        .md-link:hover { text-decoration-color: var(--accent); }
        mark {
          background: rgba(250, 204, 21, 0.34);
          color: inherit;
          padding: 0 3px;
          border-radius: 3px;
        }
        kbd {
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 10.5px;
          padding: 1px 5px;
          border-radius: 4px;
          background: var(--surface-muted);
          border: 1px solid var(--border-subtle);
          box-shadow: 0 1px 0 var(--border-subtle);
        }
        .md-img {
          max-width: 100%;
          border-radius: 8px;
          border: 1px solid var(--border-subtle);
          display: block;
          margin: 4px 0;
        }

        /* Lists & Checklists */
        .md-list {
          margin: 0;
          padding-left: 19px;
          display: flex;
          flex-direction: column;
          gap: 4px;
        }
        .md-list .md-list { margin-top: 4px; }
        .md-list > li::marker {
          color: var(--accent);
          font-weight: 600;
        }
        .md-task-list {
          list-style: none;
          padding-left: 2px;
        }
        .md-task-item {
          display: flex;
          align-items: flex-start;
          gap: 7px;
        }
        .md-checkbox {
          flex-shrink: 0;
          width: 14px;
          height: 14px;
          margin-top: 3px;
          border-radius: 3.5px;
          border: 1.3px solid var(--ink-tertiary);
          display: inline-flex;
          align-items: center;
          justify-content: center;
          font-size: 10px;
          font-weight: 800;
          color: #fff;
        }
        .md-checkbox.checked {
          background: var(--sage);
          border-color: var(--sage);
        }
        .md-task-item.is-done > .md-task-body {
          color: var(--ink-tertiary);
          text-decoration: line-through;
        }
        .md-task-body { flex: 1; min-width: 0; }

        /* Blockquotes & GitHub Callouts */
        .md-quote {
          margin: 0;
          padding: 7px 11px;
          border-left: 3px solid var(--accent);
          border-radius: 0 8px 8px 0;
          background: var(--accent-soft);
          color: var(--ink-secondary);
          display: flex;
          flex-direction: column;
          gap: 5px;
        }
        .md-callout {
          border-radius: 9px;
          padding: 8px 11px;
          border-left: 3px solid var(--accent);
          background: var(--accent-soft);
        }
        .md-callout-title {
          font-size: 11.5px;
          font-weight: 700;
          margin-bottom: 4px;
          display: flex;
          align-items: center;
          gap: 5px;
          color: var(--accent);
        }
        .md-callout-tip { border-left-color: var(--sage); background: var(--sage-soft); }
        .md-callout-tip .md-callout-title { color: var(--sage); }
        .md-callout-warning { border-left-color: var(--amber); background: var(--amber-soft); }
        .md-callout-warning .md-callout-title { color: var(--amber); }
        .md-callout-caution { border-left-color: var(--danger); background: rgba(220, 38, 38, 0.11); }
        .md-callout-caution .md-callout-title { color: var(--danger); }

        /* Full-Spec Tables (GFM + Raw HTML colspan/rowspan) */
        .md-table-box {
          border: 1px solid var(--border-subtle);
          border-radius: 9px;
          overflow: hidden;
          background: var(--code-bg);
          margin: 2px 0;
        }
        .md-table-bar, .md-code-head {
          display: flex;
          align-items: center;
          justify-content: space-between;
          padding: 4px 10px;
          background: var(--code-head);
          border-bottom: 1px solid var(--border-subtle);
          user-select: none;
          -webkit-user-select: none;
        }
        .md-table-label, .md-code-lang {
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 10px;
          font-weight: 600;
          color: var(--ink-tertiary);
        }
        .md-mini-btn {
          all: unset;
          cursor: pointer;
          font-size: 10px;
          font-weight: 600;
          color: var(--ink-tertiary);
          padding: 2px 6px;
          border-radius: 5px;
          transition: background 0.14s, color 0.14s;
        }
        .md-mini-btn:hover {
          background: var(--accent-soft);
          color: var(--accent);
        }
        .md-mini-btn.copied { color: var(--sage); }
        .md-table-scroll {
          width: 100%;
          overflow-x: auto;
          overflow-y: hidden;
        }
        .md-table, .md-table-scroll table {
          width: 100%;
          border-collapse: collapse;
          font-size: 11.6px;
          line-height: 1.5;
          table-layout: auto;
        }
        .md-table th, .md-table td, .md-table-scroll th, .md-table-scroll td {
          padding: 6.5px 10px;
          border-bottom: 1px solid var(--border-subtle);
          border-right: 1px solid var(--border-subtle);
          vertical-align: top;
          word-break: break-word;
          overflow-wrap: break-word;
        }
        .md-table th:last-child, .md-table td:last-child, .md-table-scroll th:last-child, .md-table-scroll td:last-child {
          border-right: none;
        }
        .md-table tr:last-child td, .md-table-scroll tbody tr:last-child td {
          border-bottom: none;
        }
        .md-table thead th, .md-table-scroll thead th {
          background: var(--surface-muted);
          color: var(--ink-primary);
          font-weight: 700;
          font-size: 11.3px;
        }
        .md-table tbody tr:nth-child(even), .md-table-scroll tbody tr:nth-child(even) {
          background: var(--row-alt);
        }
        .md-table tbody tr:hover, .md-table-scroll tbody tr:hover {
          background: var(--row-hover);
        }

        /* Code Blocks */
        .md-code-box {
          border: 1px solid var(--border-subtle);
          border-radius: 9px;
          overflow: hidden;
          background: var(--code-bg);
        }
        .md-pre {
          margin: 0;
          padding: 10px 11px;
          overflow-x: auto;
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 11.5px;
          line-height: 1.55;
          color: var(--ink-primary);
          tab-size: 2;
        }
        .tok-kw { color: var(--tok-kw); font-weight: 600; }
        .tok-str { color: var(--tok-str); }
        .tok-cmt { color: var(--tok-cmt); font-style: italic; }
        .tok-num { color: var(--tok-num); }
        .tok-prop { color: var(--tok-prop); }
        .tok-diff-add { display: inline-block; width: 100%; background: rgba(16, 185, 129, 0.16); color: var(--sage); }
        .tok-diff-del { display: inline-block; width: 100%; background: rgba(239, 68, 68, 0.16); color: var(--danger); }
        .tok-meta { color: var(--accent); font-weight: 600; }

        /* Details, Definition Lists, Footnotes, Math */
        .md-details {
          border: 1px solid var(--border-subtle);
          border-radius: 8px;
          padding: 6px 10px;
          background: var(--surface-muted);
        }
        .md-details > summary {
          cursor: pointer;
          font-weight: 600;
          color: var(--ink-primary);
          user-select: none;
        }
        .md-details-body { margin-top: 6px; }
        .md-dl { margin: 0; }
        .md-dl dt { font-weight: 700; color: var(--ink-primary); margin-top: 4px; }
        .md-dl dd { margin: 2px 0 4px 16px; color: var(--ink-secondary); }
        .md-footnotes {
          margin-top: 6px;
          padding-top: 6px;
          border-top: 1px solid var(--border-subtle);
          font-size: 11px;
          color: var(--ink-tertiary);
        }
        .md-footnotes ol { margin: 0; padding-left: 16px; }
        .md-fn-ref { color: var(--accent); font-size: 9.5px; font-weight: 700; margin-left: 1px; }
        .md-math-inline, .md-math-block {
          font-family: "STIXGeneral", "Times New Roman", Georgia, serif;
        }
        .md-math-inline {
          padding: 0 2px;
          font-size: 13.2px;
        }
        .md-math-block {
          text-align: center;
          padding: 8px 12px;
          border-radius: 8px;
          background: var(--surface-muted);
          font-size: 14.5px;
          overflow-x: auto;
        }
        .md-mfrac {
          display: inline-flex;
          flex-direction: column;
          align-items: center;
          vertical-align: middle;
          margin: 0 2px;
          font-size: 0.9em;
        }
        .md-mnum { border-bottom: 1px solid currentColor; padding: 0 3px 1px 3px; line-height: 1.15; }
        .md-mden { padding: 1px 3px 0 3px; line-height: 1.15; }
        .md-mrad { border-top: 1px solid currentColor; padding: 0 2px; }
        .md-mtext { font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; font-size: 0.88em; }

        /* Action Receipts & Bubble Footer */
        .receipts {
          display: flex;
          flex-direction: column;
          align-items: flex-start;
          gap: 4px;
          margin-top: 2px;
        }
        .receipt-pill {
          font-size: 11px;
          font-weight: 600;
          padding: 3px 9px;
          border-radius: 999px;
          background: var(--sage-soft);
          color: var(--ink-primary);
        }
        .receipt-pill.warn { background: var(--amber-soft); }
        .msg-footer {
          display: flex;
          align-items: center;
          gap: 7px;
          flex-wrap: wrap;
          margin-top: 2px;
          user-select: none;
          -webkit-user-select: none;
        }
        .model-tag {
          font-family: "SF Mono", ui-monospace, Menlo, monospace;
          font-size: 9.8px;
          color: var(--ink-tertiary);
        }
        .date-badge {
          font-size: 10.5px;
          font-weight: 600;
          padding: 2px 8px;
          border-radius: 999px;
          background: var(--sage-soft);
          color: var(--sage);
        }
        .footer-spacer { flex: 1; }
        .footer-btn {
          all: unset;
          cursor: pointer;
          font-size: 10.5px;
          font-weight: 600;
          color: var(--ink-tertiary);
          background: var(--chip-bg);
          border: 1px solid var(--border-subtle);
          padding: 2.5px 8px;
          border-radius: 999px;
          transition: opacity 0.14s, color 0.14s, background 0.14s;
        }
        .footer-btn:hover { color: var(--ink-primary); }
        .footer-btn.copied { color: var(--sage); }

        /* Jump-to-bottom floating pill when user scrolls up while streaming */
        #jump-bottom {
          position: fixed;
          right: 16px;
          bottom: 12px;
          all: unset;
          position: fixed;
          right: 16px;
          bottom: 12px;
          cursor: pointer;
          font-size: 11px;
          font-weight: 600;
          padding: 4px 10px;
          border-radius: 999px;
          background: var(--accent);
          color: #fff;
          box-shadow: 0 4px 12px rgba(0,0,0,0.22);
          display: none;
          user-select: none;
          -webkit-user-select: none;
        }
        #jump-bottom.visible { display: inline-flex; align-items: center; gap: 4px; }
        </style>
        </head>
        <body>
        <div id="scroller">
          <div id="messages"></div>
        </div>
        <button id="jump-bottom" type="button">↓ 回到最新</button>

        <script>
        \##(markdownParserJS)
        </script>
        <script>
        (function() {
          const scroller = document.getElementById('scroller');
          const messagesEl = document.getElementById('messages');
          const jumpBtn = document.getElementById('jump-bottom');

          let userScrolledUp = false;
          let streamCache = { msgId: null, blocks: [], blockNodes: [], footnotesKey: '', prevLastIdx: -1 };
          let pendingStream = null;
          let rafScheduled = false;
          let rawContentById = Object.create(null);

          function postHost(payload) {
            try {
              window.webkit.messageHandlers.loomaChat.postMessage(payload);
            } catch (_) {}
          }

          function isNearBottom() {
            return (scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight) <= 38;
          }

          scroller.addEventListener('scroll', function() {
            const near = isNearBottom();
            userScrolledUp = !near;
            if (near) jumpBtn.classList.remove('visible');
          }, { passive: true });

          jumpBtn.addEventListener('click', function() {
            userScrolledUp = false;
            jumpBtn.classList.remove('visible');
            scroller.scrollTop = scroller.scrollHeight;
          });

          document.addEventListener('keydown', function(e) {
            if (e.key === 'Escape') {
              postHost({ type: 'escape' });
            }
          });

          // Delegated click handler for links, copy buttons, thinking toggles, and undo actions
          messagesEl.addEventListener('click', function(e) {
            const link = e.target.closest('a.md-link');
            if (link && link.getAttribute('href')) {
              e.preventDefault();
              postHost({ type: 'openLink', url: link.getAttribute('href') });
              return;
            }
            const thinkBtn = e.target.closest('.think-toggle');
            if (thinkBtn) {
              const box = thinkBtn.closest('.think-box');
              if (box) {
                box.classList.toggle('collapsed');
                box.dataset.userToggled = '1';
                const arrow = thinkBtn.querySelector('.think-arrow');
                if (arrow) arrow.textContent = box.classList.contains('collapsed') ? '▾' : '▴';
              }
              return;
            }
            const btn = e.target.closest('button[data-action]');
            if (!btn) return;
            const action = btn.dataset.action;
            if (action === 'copy-msg') {
              const id = btn.dataset.msgId;
              const raw = rawContentById[id] || '';
              postHost({ type: 'copyText', text: raw });
              flashCopied(btn, '复制', '✓ 已复制');
            } else if (action === 'copy-code') {
              const box = btn.closest('.md-code-box');
              const codeEl = box && box.querySelector('code[data-raw-code]');
              const text = codeEl ? codeEl.textContent : '';
              postHost({ type: 'copyText', text: text });
              flashCopied(btn, '复制代码', '✓ 已复制');
            } else if (action === 'copy-table') {
              const box = btn.closest('.md-table-box');
              const table = box && box.querySelector('table');
              if (table) {
                const rows = Array.from(table.querySelectorAll('tr')).map(function(tr) {
                  return Array.from(tr.querySelectorAll('th, td')).map(function(td) {
                    return td.innerText.replace(/\n+/g, ' ').trim();
                  }).join('\t');
                }).join('\n');
                postHost({ type: 'copyText', text: rows });
                flashCopied(btn, '复制表格', '✓ 已复制');
              }
            } else if (action === 'undo-tx') {
              const txId = btn.dataset.txId;
              if (txId) postHost({ type: 'undoTransaction', txId: txId });
            }
          });

          function flashCopied(btn, origLabel, doneLabel) {
            btn.classList.add('copied');
            btn.textContent = doneLabel;
            clearTimeout(btn._copyTimer);
            btn._copyTimer = setTimeout(function() {
              btn.classList.remove('copied');
              btn.textContent = origLabel;
            }, 1400);
          }

          function hexToRgba(hex, alpha) {
            const clean = String(hex || '#7C3AED').replace('#', '');
            if (clean.length !== 6) return 'rgba(124,58,237,' + alpha + ')';
            const r = parseInt(clean.slice(0, 2), 16);
            const g = parseInt(clean.slice(2, 4), 16);
            const b = parseInt(clean.slice(4, 6), 16);
            return 'rgba(' + r + ',' + g + ',' + b + ',' + alpha + ')';
          }

          window.__loomaSetTheme = function(isDark, accentHex) {
            document.documentElement.classList.toggle('dark', !!isDark);
            if (accentHex) {
              const root = document.documentElement.style;
              root.setProperty('--accent', accentHex);
              root.setProperty('--accent-soft', hexToRgba(accentHex, isDark ? 0.17 : 0.11));
              root.setProperty('--accent-border', hexToRgba(accentHex, isDark ? 0.34 : 0.25));
              root.setProperty('--row-hover', hexToRgba(accentHex, isDark ? 0.10 : 0.06));
            }
          };

          function buildMessageNode(msg) {
            const esc = LoomaMarkdown.escHtml;
            rawContentById[msg.id] = msg.content || '';

            const el = document.createElement('div');
            el.dataset.msgId = msg.id;

            if (msg.isContextDivider) {
              if (msg.reasoningContent) {
                el.innerHTML = '<details class="msg-compact-card">'
                  + '<summary><span class="compact-badge">✦ 记忆已压缩</span>'
                  + '<span class="compact-headline">' + esc(msg.content || '上下文已压缩归档') + '</span>'
                  + '<span class="compact-chevron">▾</span></summary>'
                  + '<div class="compact-body md-body">' + LoomaMarkdown.renderMarkdown(msg.reasoningContent, false) + '</div>'
                  + '</details>';
              } else {
                el.className = 'msg-divider';
                el.textContent = msg.content || '';
              }
              return el;
            }

            if (msg.role === 'user') {
              el.className = 'msg-user-wrap';
              let chipsHtml = '';
              if (msg.attachmentSummary || (msg.mentionNames && msg.mentionNames.length)) {
                chipsHtml += '<div class="msg-chips">';
                if (msg.attachmentSummary) chipsHtml += '<span class="msg-chip">' + esc(msg.attachmentSummary) + '</span>';
                (msg.mentionNames || []).forEach(function(m) {
                  chipsHtml += '<span class="msg-chip">' + esc(m) + '</span>';
                });
                chipsHtml += '</div>';
              }
              el.innerHTML = chipsHtml + '<div class="msg-user-bubble">' + esc(msg.content || '') + '</div>';
              return el;
            }

            // Assistant message card
            el.className = 'msg-ai-card';
            let html = '';

            if (msg.reasoningContent) {
              const expanded = msg.isStreaming && !msg.content;
              const title = (msg.isStreaming && !msg.content)
                ? '正在深度思考…'
                : ('深度思考过程（' + msg.reasoningContent.length + ' 字）');
              html += '<div class="think-box' + (expanded ? '' : ' collapsed') + '">'
                + '<button class="think-toggle" type="button"><span class="think-title">✦ ' + esc(title) + '</span><span class="think-arrow">' + (expanded ? '▴' : '▾') + '</span></button>'
                + '<div class="think-body">' + esc(msg.reasoningContent) + '</div>'
                + '</div>';
            }

            if (msg.isStreaming) {
              html += '<div class="stream-wait"' + ((msg.content || msg.reasoningContent) ? ' style="display:none"' : '') + '><div class="spinner"></div><span class="stream-status">正在生成回复…</span></div>';
              html += '<div class="md-body stream-md-root"></div>';
              html += '<div class="stream-footer"><span class="pulse-dot"></span><span class="stream-foot-label">流式生成中</span></div>';
            } else if (msg.content) {
              html += '<div class="md-body">' + LoomaMarkdown.renderMarkdown(msg.content, false) + '</div>';
            }

            if (msg.executedActionsSummary && msg.executedActionsSummary.length) {
              html += '<div class="receipts">';
              msg.executedActionsSummary.forEach(function(r) {
                const warn = r.indexOf('需在') === 0 || r.indexOf('⚠️') === 0;
                const prefix = r.indexOf('⚠️') === 0 ? '' : (warn ? '🔒 ' : '⚡ ');
                html += '<span class="receipt-pill' + (warn ? ' warn' : '') + '">' + prefix + esc(r) + '</span>';
              });
              html += '</div>';
            }

            if (!msg.isStreaming) {
              html += '<div class="msg-footer">';
              if (msg.modelName) {
                const label = msg.effortLabel ? (msg.modelName + ' · ' + msg.effortLabel) : msg.modelName;
                html += '<span class="model-tag">' + esc(label) + '</span>';
              }
              if (msg.parsedDateBadge) {
                html += '<span class="date-badge">' + esc(msg.parsedDateBadge) + '</span>';
              }
              if (msg.transactionId && msg.canUndoTransaction) {
                html += '<button class="footer-btn" data-action="undo-tx" data-tx-id="' + esc(msg.transactionId) + '" type="button">↩ 撤销修改</button>';
              }
              html += '<span class="footer-spacer"></span>';
              html += '<button class="footer-btn" data-action="copy-msg" data-msg-id="' + esc(msg.id) + '" type="button">复制</button>';
              html += '</div>';
            }

            el.innerHTML = html;
            return el;
          }

          window.__loomaSyncMessages = function(msgs) {
            const wasNearBottom = isNearBottom();
            streamCache = { msgId: null, blocks: [], blockNodes: [], footnotesKey: '', prevLastIdx: -1 };
            rawContentById = Object.create(null);

            const frag = document.createDocumentFragment();
            for (let i = 0; i < msgs.length; i++) {
              frag.appendChild(buildMessageNode(msgs[i]));
            }
            messagesEl.innerHTML = '';
            messagesEl.appendChild(frag);

            if (wasNearBottom || !userScrolledUp) {
              requestAnimationFrame(function() {
                scroller.scrollTop = scroller.scrollHeight;
              });
            }
          };

          function applyStreamFrame() {
            rafScheduled = false;
            const p = pendingStream;
            if (!p) return;
            pendingStream = null;

            const card = messagesEl.querySelector('[data-msg-id="' + CSS.escape(p.msgId) + '"]');
            if (!card) return;
            rawContentById[p.msgId] = p.visibleContent || '';

            // 1. Update reasoning accordion incrementally
            let thinkBox = card.querySelector('.think-box');
            if (p.reasoningContent) {
              if (!thinkBox) {
                thinkBox = document.createElement('div');
                thinkBox.className = 'think-box';
                thinkBox.innerHTML = '<button class="think-toggle" type="button"><span class="think-title"></span><span class="think-arrow">▴</span></button><div class="think-body"></div>';
                card.insertBefore(thinkBox, card.firstChild);
              }
              const titleEl = thinkBox.querySelector('.think-title');
              const bodyEl = thinkBox.querySelector('.think-body');
              const arrowEl = thinkBox.querySelector('.think-arrow');
              if (titleEl) {
                titleEl.textContent = p.visibleContent
                  ? ('✦ 深度思考过程（' + p.reasoningContent.length + ' 字）')
                  : '✦ 正在深度思考…';
              }
              if (bodyEl && bodyEl.textContent !== p.reasoningContent) {
                bodyEl.textContent = p.reasoningContent;
                bodyEl.scrollTop = bodyEl.scrollHeight;
              }
              // Auto-collapse thinking box cleanly once visible answer begins (unless user manually toggled!)
              if (p.visibleContent && !thinkBox.dataset.userToggled) {
                thinkBox.classList.add('collapsed');
                if (arrowEl) arrowEl.textContent = '▾';
              }
            }

            // 2. Update waiting spinner / status label
            const waitEl = card.querySelector('.stream-wait');
            const statusEl = card.querySelector('.stream-status');
            if (waitEl) {
              waitEl.style.display = (!p.visibleContent && !p.reasoningContent) ? 'flex' : 'none';
            }
            if (statusEl && p.statusStep) {
              statusEl.textContent = p.statusStep;
            }
            const footLabel = card.querySelector('.stream-foot-label');
            if (footLabel) {
              footLabel.textContent = p.visibleContent ? '流式生成中' : (p.reasoningContent ? '深度思考中' : '准备中');
            }

            // 3. O(1) Incremental Block-Level Markdown DOM Patch!
            //    Settled earlier blocks (0 .. blocks.length - 2) are NEVER re-parsed or replaced!
            const mdRoot = card.querySelector('.stream-md-root');
            if (mdRoot) {
              if (streamCache.msgId !== p.msgId) {
                streamCache = { msgId: p.msgId, blocks: [], blockNodes: [], footnotesKey: '', prevLastIdx: -1 };
                mdRoot.innerHTML = '';
              }
              const extracted = LoomaMarkdown.extractFootnotes(p.visibleContent || '');
              const newBlocks = LoomaMarkdown.splitTopLevelBlocks(extracted.body);
              const fnKeys = Object.keys(extracted.footnotes);
              const fnKeySig = fnKeys.map(function(k) { return k + ':' + extracted.footnotes[k]; }).join('\u0001');
              const fnChanged = (fnKeySig !== streamCache.footnotesKey);

              if (fnChanged) {
                streamCache.blocks = [];
                streamCache.blockNodes = [];
                streamCache.footnotesKey = fnKeySig;
                streamCache.prevLastIdx = -1;
                mdRoot.innerHTML = '';
              }

              // Remove stale footnote section before patching blocks
              const oldFn = mdRoot.querySelector('.md-footnotes');
              if (oldFn) oldFn.remove();

              // Truncate extra nodes if stream shrunk (rare e.g. action fence masked)
              while (streamCache.blockNodes.length > newBlocks.length) {
                const removed = streamCache.blockNodes.pop();
                if (removed && removed.parentNode) removed.parentNode.removeChild(removed);
                streamCache.blocks.pop();
              }

              const newLastIdx = newBlocks.length - 1;
              for (let i = 0; i < newBlocks.length; i++) {
                const isLast = (i === newLastIdx);
                const prevRaw = streamCache.blocks[i];
                const curRaw = newBlocks[i];
                const transitionedToSettled = (!isLast && i === streamCache.prevLastIdx);
                // Keep already-settled blocks 100% untouched in DOM!
                if (!transitionedToSettled && prevRaw === curRaw && streamCache.blockNodes[i]) {
                  continue;
                }
                const html = LoomaMarkdown.renderSingleBlock(curRaw, isLast, extracted.footnotes);
                let holder = streamCache.blockNodes[i];
                if (!holder) {
                  holder = document.createElement('div');
                  holder.className = 'md-blk';
                  mdRoot.appendChild(holder);
                  streamCache.blockNodes[i] = holder;
                }
                holder.innerHTML = html;
                streamCache.blocks[i] = curRaw;
              }
              streamCache.prevLastIdx = newLastIdx;

              if (fnKeys.length > 0) {
                const sec = document.createElement('section');
                sec.className = 'md-footnotes';
                const ol = document.createElement('ol');
                for (let k = 0; k < fnKeys.length; k++) {
                  const key = fnKeys[k];
                  const li = document.createElement('li');
                  li.innerHTML = '<span class="md-fn-key">[' + LoomaMarkdown.escHtml(key) + ']</span> ' + LoomaMarkdown.renderMarkdown(extracted.footnotes[key], false);
                  ol.appendChild(li);
                }
                sec.appendChild(ol);
                mdRoot.appendChild(sec);
              }
            }

            if (!userScrolledUp) {
              scroller.scrollTop = scroller.scrollHeight;
            } else {
              jumpBtn.classList.add('visible');
            }
          }

          window.__loomaUpdateStream = function(msgId, visibleContent, reasoningContent, statusStep) {
            pendingStream = {
              msgId: msgId,
              visibleContent: visibleContent || '',
              reasoningContent: reasoningContent || '',
              statusStep: statusStep || ''
            };
            if (!rafScheduled) {
              rafScheduled = true;
              requestAnimationFrame(applyStreamFrame);
            }
          };
        })();
        </script>
        </body>
        </html>
        """##
    }
}

// MARK: - Zero-Cycle Script Message Proxy & Transparent Reusable WKWebView

private final class WeakChatScriptHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

/// Custom transparent WKWebView subclass tailored for Looma's floating glass panel.
private final class LoomaChatWKWebView: WKWebView {
    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Single pre-warmed reusable WebKit chat engine so expanding/collapsing the chat drawer is 0ms instant
/// and live streaming runs 100% inside WebKit's dedicated GPU WebContent process!
@MainActor
final class AIChatWebViewPool: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    static let shared = AIChatWebViewPool()

    private(set) var webView: WKWebView?
    private var isLoaded = false
    private var lastSyncedPayloads: [AIChatWebMessagePayload] = []
    private var lastThemeKey: (Bool, String)? = nil
    private var pendingMessages: [AIChatWebMessagePayload]? = nil
    private var pendingTheme: (Bool, String)? = nil
    private var pendingStreamUpdate: (String, String, String, String)? = nil
    private var trailingStreamWorkItem: DispatchWorkItem? = nil
    private var streamCancellable: AnyCancellable? = nil
    private var lastStreamPushTime: TimeInterval = 0

    var onUndoTransaction: ((UUID) -> Void)?
    var onEscapePressed: (() -> Void)?

    func ensurePrepared() -> WKWebView {
        if let existing = webView {
            return existing
        }
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        let ucc = WKUserContentController()
        ucc.add(WeakChatScriptHandler(delegate: self), name: "loomaChat")
        cfg.userContentController = ucc

        let wv = LoomaChatWKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = self
        wv.setValue(false, forKey: "drawsBackground")
        wv.underPageBackgroundColor = .clear
        wv.allowsMagnification = false
        wv.loadHTMLString(AIChatMarkdownEngine.buildShellHTML(), baseURL: nil)
        self.webView = wv
        return wv
    }

    func bindLiveStream(_ liveStream: AIStreamLiveBuffer) {
        streamCancellable?.cancel()
        streamCancellable = Publishers.CombineLatest3(
            liveStream.$visibleContent,
            liveStream.$reasoningContent,
            liveStream.$statusStep
        )
        .sink { [weak self, weak liveStream] visible, reasoning, statusStep in
            guard let self, let liveStream, let msgId = liveStream.streamingMessageId else { return }
            self.pushLiveStream(
                messageId: msgId.uuidString,
                visibleContent: visible,
                reasoningContent: reasoning,
                statusStep: statusStep
            )
        }
    }

    func syncTheme(isDark: Bool, accentHex: String) {
        if let last = lastThemeKey, last.0 == isDark && last.1 == accentHex {
            return
        }
        lastThemeKey = (isDark, accentHex)
        guard isLoaded, let wv = webView else {
            pendingTheme = (isDark, accentHex)
            return
        }
        let js = "window.__loomaSetTheme && window.__loomaSetTheme(\(isDark ? "true" : "false"), \(jsStringLiteral(accentHex)));"
        wv.evaluateJavaScript(js, completionHandler: nil)
    }

    func syncMessages(_ payloads: [AIChatWebMessagePayload]) {
        if payloads == lastSyncedPayloads && pendingMessages == nil {
            return
        }
        lastSyncedPayloads = payloads
        guard isLoaded, let wv = webView else {
            pendingMessages = payloads
            return
        }
        guard let data = try? JSONEncoder().encode(payloads),
              let json = String(data: data, encoding: .utf8) else { return }
        wv.evaluateJavaScript("window.__loomaSyncMessages && window.__loomaSyncMessages(\(json));", completionHandler: nil)
    }

    func pushLiveStream(
        messageId: String,
        visibleContent: String,
        reasoningContent: String,
        statusStep: String,
        force: Bool = false
    ) {
        let now = Date.timeIntervalSinceReferenceDate
        let minInterval: TimeInterval = 0.042
        let elapsed = now - lastStreamPushTime

        // Rate-limit IPC bridge to ~24fps with guaranteed trailing-edge flush so bursts never drop the last chunk!
        if !force && elapsed < minInterval && (!visibleContent.isEmpty || !reasoningContent.isEmpty) {
            pendingStreamUpdate = (messageId, visibleContent, reasoningContent, statusStep)
            if trailingStreamWorkItem == nil {
                let remaining = max(0.01, minInterval - elapsed)
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.trailingStreamWorkItem = nil
                        if let pending = self.pendingStreamUpdate {
                            self.pendingStreamUpdate = nil
                            self.flushStreamToJS(
                                messageId: pending.0,
                                visibleContent: pending.1,
                                reasoningContent: pending.2,
                                statusStep: pending.3
                            )
                        }
                    }
                }
                trailingStreamWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
            }
            return
        }

        trailingStreamWorkItem?.cancel()
        trailingStreamWorkItem = nil
        pendingStreamUpdate = nil
        flushStreamToJS(
            messageId: messageId,
            visibleContent: visibleContent,
            reasoningContent: reasoningContent,
            statusStep: statusStep
        )
    }

    private func flushStreamToJS(messageId: String, visibleContent: String, reasoningContent: String, statusStep: String) {
        lastStreamPushTime = Date.timeIntervalSinceReferenceDate
        guard isLoaded, let wv = webView else {
            pendingStreamUpdate = (messageId, visibleContent, reasoningContent, statusStep)
            return
        }
        let js = "window.__loomaUpdateStream && window.__loomaUpdateStream(\(jsStringLiteral(messageId)), \(jsStringLiteral(visibleContent)), \(jsStringLiteral(reasoningContent)), \(jsStringLiteral(statusStep)));"
        wv.evaluateJavaScript(js, completionHandler: nil)
    }

    private func jsStringLiteral(_ str: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [str]),
              let arr = String(data: data, encoding: .utf8),
              arr.count >= 2 else {
            return "\"\""
        }
        return String(arr.dropFirst().dropLast())
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        if let theme = pendingTheme ?? lastThemeKey {
            pendingTheme = nil
            let js = "window.__loomaSetTheme && window.__loomaSetTheme(\(theme.0 ? "true" : "false"), \(jsStringLiteral(theme.1)));"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
        let msgsToPush = pendingMessages ?? lastSyncedPayloads
        pendingMessages = nil
        if let data = try? JSONEncoder().encode(msgsToPush),
           let json = String(data: data, encoding: .utf8) {
            webView.evaluateJavaScript("window.__loomaSyncMessages && window.__loomaSyncMessages(\(json));", completionHandler: nil)
        }
        if let stream = pendingStreamUpdate {
            pendingStreamUpdate = nil
            let js = "window.__loomaUpdateStream && window.__loomaUpdateStream(\(jsStringLiteral(stream.0)), \(jsStringLiteral(stream.1)), \(jsStringLiteral(stream.2)), \(jsStringLiteral(stream.3)));"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }
        switch type {
        case "copyText":
            if let text = dict["text"] as? String {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        case "openLink":
            if let raw = dict["url"] as? String,
               let url = URL(string: raw),
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" || scheme == "mailto" {
                NSWorkspace.shared.open(url)
            }
        case "undoTransaction":
            if let txStr = dict["txId"] as? String, let txId = UUID(uuidString: txStr) {
                onUndoTransaction?(txId)
            }
        case "escape":
            onEscapePressed?()
        default:
            break
        }
    }
}

// MARK: - SwiftUI Representable Hosting the Reusable Transparent Chat WebView

struct AIChatTranscriptWebView: NSViewRepresentable {
    let messages: [AIChatWebMessagePayload]
    let liveStream: AIStreamLiveBuffer
    let isDarkGlass: Bool
    let accentHex: String
    let onUndoTransaction: (UUID) -> Void
    let onEscapePressed: () -> Void

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        let pool = AIChatWebViewPool.shared
        let wv = pool.ensurePrepared()
        attachWebView(wv, into: container)
        pool.onUndoTransaction = onUndoTransaction
        pool.onEscapePressed = onEscapePressed
        pool.bindLiveStream(liveStream)
        pool.syncTheme(isDark: isDarkGlass, accentHex: accentHex)
        pool.syncMessages(messages)
        if let sid = liveStream.streamingMessageId {
            pool.pushLiveStream(
                messageId: sid.uuidString,
                visibleContent: liveStream.visibleContent,
                reasoningContent: liveStream.reasoningContent,
                statusStep: liveStream.statusStep,
                force: true
            )
        }
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        let pool = AIChatWebViewPool.shared
        let wv = pool.ensurePrepared()
        attachWebView(wv, into: container)
        pool.onUndoTransaction = onUndoTransaction
        pool.onEscapePressed = onEscapePressed
        pool.syncTheme(isDark: isDarkGlass, accentHex: accentHex)
        pool.syncMessages(messages)
    }

    private func attachWebView(_ wv: WKWebView, into container: NSView) {
        guard wv.superview !== container else { return }
        wv.removeFromSuperview()
        wv.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            wv.topAnchor.constraint(equalTo: container.topAnchor),
            wv.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}
