'use strict';

// ArkUI handles attachments. Keep the browser from opening dropped files.
window.addEventListener('dragover', event => event.preventDefault());
window.addEventListener('drop', event => event.preventDefault());

const log = document.querySelector('main');

window.setChatTheme = ([fill, foreground, lightInk, darkInk, lightBubble, darkBubble], wallpaper) => {
  const root = document.documentElement;
  root.style.setProperty('--fill', fill);
  root.style.setProperty('--on-fill', foreground);
  root.style.setProperty('--light-accent', lightInk);
  root.style.setProperty('--dark-accent', darkInk);
  root.style.setProperty('--light-bubble', lightBubble);
  root.style.setProperty('--dark-bubble', darkBubble);
  root.classList.toggle('wallpaper', wallpaper);
};

// texmath only matches `\[...\]` as a block rule, so inside a paragraph the escape rule turns it into `[`.
texmath.rules.brackets.inline.push({
  name: 'math_inline_display',
  rex: /\\\[([\s\S]+?)\\\]/gy,
  tmpl: '<eqn>$1</eqn>',
  tag: '\\[',
  displayMode: true
});

const md = markdownit({ html: false, breaks: true })
  .use(texmath, {
    engine: katex,
    delimiters: ['dollars', 'brackets'],
    katexOptions: { throwOnError: false, trust: false, maxSize: 20 }
  });

// Keep the local renderer on this page, even for links in generated replies.
md.renderer.rules.link_open = () => '<span class="link">';
md.renderer.rules.link_close = () => '</span>';
md.renderer.rules.image = (tokens, i) => md.utils.escapeHtml(tokens[i].content);

function bubble(role, text, label = role === 'preview' ? '输入预览' : '我', finalAnswer = false) {
  const node = document.createElement('article');
  node.className = role;
  node.setAttribute('aria-label', label);
  renderText(node, text, finalAnswer);
  return node;
}

function questionBubble(turn) {
  const node = bubble('user', turn.question);
  for (const file of turn.files || []) {
    const label = document.createElement('div');
    label.className = 'file-label';
    label.textContent = '📎 ' + file.name;
    node.append(label);
  }
  if (!turn.images?.length) return node;
  const gallery = document.createElement('div');
  gallery.className = 'attachments';
  turn.images.forEach(({ thumbnail }, index) => {
    if (!thumbnail.startsWith('data:image/jpeg;base64,')) return;
    const button = document.createElement('button');
    button.type = 'button';
    const image = document.createElement('img');
    image.alt = '预览图片 ' + (index + 1);
    image.src = thumbnail;
    button.append(image);
    button.addEventListener('click', () => window.chatActions.perform('preview:' + index, turn.seq));
    gallery.append(button);
  });
  node.prepend(gallery);
  return node;
}

function renderText(node, text, finalAnswer = false) {
  try {
    node.innerHTML = md.render(finalAnswer ? joinHeadingMath(text) : text);
  } catch {
    node.textContent = text;
  }
}

function disclosure() {
  const node = document.createElement('details');
  node.append(document.createElement('summary'), document.createElement('div'));
  return node;
}

function renderStep(row) {
  const step = row.step;
  if (step.kind !== 'text' && !row.open) return;
  const body = step.kind === 'text' ? row : row.lastElementChild;
  if (step.kind === 'tool') {
    body.textContent = '调用参数\n' + (step.args || '{}') + '\n\n返回结果\n' + row.output;
  } else {
    renderText(body, step.text);
  }
}

function renderSteps(panel) {
  if (!panel.open) return;
  const list = panel.lastElementChild;
  let thought = 0;
  panel.steps.forEach((step, index) => {
    let row = list.children[index];
    if (row?.step.kind !== step.kind) {
      const next = step.kind === 'text' ? document.createElement('div') : disclosure();
      next.className = step.kind;
      if (step.kind !== 'text') next.addEventListener('toggle', () => renderStep(next));
      if (row) row.replaceWith(next);
      else list.append(next);
      row = next;
    }
    if (step.kind === 'thought') thought++;
    const output = step.result === undefined ? (panel.live ? '调用中…' : '已中断') : step.result || '（空）';
    if (row.step?.text === step.text && row.output === output && row.step.args === step.args) return;
    row.step = step;
    row.output = output;
    if (step.kind === 'thought') row.firstElementChild.textContent = '思考 ' + thought;
    if (step.kind === 'tool') {
      row.firstElementChild.textContent = '调用 ' + step.text + ' 工具 ' +
        (step.result === undefined ? output : '已返回');
    }
    renderStep(row);
  });
  while (list.childElementCount > panel.steps.length) list.lastElementChild.remove();
}

function thinkingPanel(turn, panel, live = false) {
  const steps = [...(turn.steps || [])];
  if (turn.reasoning) steps.push({ kind: 'thought', text: turn.reasoning });
  if (!steps.length) {
    panel?.remove();
    return;
  }
  if (!panel) {
    panel = disclosure();
    panel.className = 'thinking';
    panel.addEventListener('toggle', () => renderSteps(panel));
  }
  panel.steps = steps;
  panel.live = live;
  const tools = steps.filter(step => step.kind === 'tool');
  const last = tools[tools.length - 1];
  panel.firstElementChild.textContent = '思考过程' + (tools.length ? ' · ' + tools.length + ' 次工具调用' : '') +
    (live && last && last.result === undefined ? ' · 正在调用' + last.text : '');
  renderSteps(panel);
  return panel;
}

// A newline can end an ATX heading, or a standalone = or - inside math can
// turn the preceding paragraph into a Setext heading before texmath runs.
function joinHeadingMath(text) {
  if (!/(?:\\[\[(]|\$)/.test(text) || !/^ {0,3}(?:#{1,6}[ \t]|(?:=+|-+)[ \t]*$)/m.test(text)) return text;
  const source = text.replace(/\r\n?/g, '\n');
  const blocks = [];
  // Use Markdown's block boundaries so examples inside code fences stay literal.
  md.block.parse(source, md, {}, blocks);
  const lines = source.split('\n');
  const offsets = [0];
  for (const line of lines) offsets.push(offsets[offsets.length - 1] + line.length + 1);
  const parts = [];
  let cursor = 0;
  const closing = { '\\[': '\\]', '\\(': '\\)', '$$': '$$', '$': '$' };
  for (const block of blocks) {
    if (block.type !== 'heading_open') continue;
    const start = block.map[0];
    const atx = block.markup.startsWith('#');
    const boundary = atx ? start : block.map[1] - 1;
    if (atx && !/^ {0,3}#{1,6}[ \t]/.test(lines[start])) continue;
    if (!atx && !/^ {0,3}(?:=+|-+)[ \t]*$/.test(lines[boundary])) continue;
    let open = '';
    let offset = 0;
    for (let i = start; i < lines.length; i++) {
      const line = lines[i];
      if (i > boundary && !open) break;
      if (i > start && /^\s*$|^ {0,3}(?:#{1,6}(?:\s|$)|`{3,}|~{3,})/.test(line)) break;
      // Skip inline code and escaped characters. Match double dollars first.
      for (const match of line.matchAll(/(`+).*?\1|\\.|\$\$?/g)) {
        const token = match[0];
        const pos = offsets[i] + match.index;
        if (pos < cursor) continue;
        if (!open) {
          if (!atx && i >= boundary) break;
          if (!closing[token]) continue;
          open = token;
          offset = pos + token.length;
        } else if (token === closing[open]) {
          // Preserve real Setext headings unless the formula spans the underline.
          if (offset < offsets[i] && (atx || i > boundary)) {
            const body = source.slice(offset, pos).replace(/\n/g, ' ').trim();
            if (body) {
              parts.push(source.slice(cursor, offset), body);
              cursor = pos;
            }
          }
          open = '';
        }
      }
    }
  }
  return cursor ? parts.join('') + source.slice(cursor) : text;
}

function reply(turn, avatarData, previousPanel) {
  const name = turn.nickname || 'AI 助手';
  const node = bubble('assistant', turn.answer, name, !!turn.answer && !turn.retry);
  const heading = document.createElement('div');
  heading.className = 'identity';
  const avatar = document.createElement('span');
  avatar.setAttribute('aria-hidden', 'true');
  avatar.textContent = name === 'AI 助手' ? 'AI' : Array.from(name)[0];
  if (typeof avatarData === 'string' && avatarData.startsWith('data:image/jpeg;base64,')) {
    const image = document.createElement('img');
    image.alt = '';
    image.loading = 'lazy';
    image.onerror = () => image.remove();
    image.src = avatarData;
    avatar.append(image);
  }
  heading.append(avatar, name);
  const panel = thinkingPanel(turn, previousPanel);
  if (panel) node.prepend(panel);
  node.prepend(heading);
  return node;
}

const preview = document.querySelector('aside');
const draft = document.querySelector('#draft');
let chatScroll = 0;
let scrollToLatest = false;
let frame;
window.previewDraft = text => {
  cancelAnimationFrame(frame);
  if (text === null) {
    preview.hidden = true;
    draft.replaceChildren();
    log.hidden = false;
    window.scrollTo(0, scrollToLatest ? document.documentElement.scrollHeight : chatScroll);
    scrollToLatest = false;
    return;
  }
  if (preview.hidden) {
    chatScroll = window.scrollY;
    log.hidden = true;
    preview.hidden = false;
  }
  frame = requestAnimationFrame(() => {
    const follow = window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 2;
    const value = text.trim();
    if (value) draft.replaceChildren(bubble('preview', value));
    else draft.replaceChildren();
    if (follow) window.scrollTo(0, document.documentElement.scrollHeight);
  });
};

function actionButton(label, action, seq) {
  const button = document.createElement('button');
  button.type = 'button';
  button.title = label;
  button.setAttribute('aria-label', label);
  const icon = action.startsWith('copy') ? 'copy' : action;
  button.innerHTML = `<svg aria-hidden="true"><use href="#icon-${icon}"/></svg>`;
  button.className = action;
  button.addEventListener('click', () => window.chatActions.perform(action, seq));
  return button;
}

function turnPair(turn, avatarData, previousPanel) {
  const pair = document.createElement('div');
  pair.id = 'turn-' + turn.seq;
  const actions = document.createElement('div');
  actions.className = 'actions';
  if (turn.retry) {
    const retry = actionButton(turn.retry === 'tools' ? '从上次工具结果重试' : '从原消息重试', 'retry', turn.seq);
    retry.textContent = '已中断 · 重试';
    actions.append(retry);
  }
  if (turn.answer) actions.append(actionButton('复制回答', 'copyAnswer', turn.seq));
  actions.append(
    actionButton('重新生成回答', 'regenerate', turn.seq),
    actionButton('创建新分支', 'branch', turn.seq),
    actionButton('删除本轮', 'delete', turn.seq));
  pair.append(questionBubble(turn));
  if (turn.question) pair.append(actionButton('复制问题', 'copyQuestion', turn.seq));
  pair.append(reply(turn, avatarData, previousPanel), actions);
  return pair;
}

window.removeTurn = seq => document.getElementById('turn-' + seq)?.remove();

let pending;
const atBottom = () => window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 24;

window.clearReply = () => {
  pending?.status?.stop();
  (pending?.node ?? pending?.pair)?.remove();
  pending = undefined;
};

window.renderTurn = (turn, avatar) => {
  const previousPanel = pending?.panel;
  window.clearReply();
  const pair = turnPair(turn, avatar, previousPanel);
  document.getElementById('turn-' + turn.seq)?.replaceWith(pair);
};

window.startRegenerate = (seq, nickname, avatar) => {
  window.clearReply();
  const pair = document.getElementById('turn-' + seq);
  const stale = pair?.querySelector('article.assistant');
  if (!stale) return;
  // renderTurn rebuilds the actions from the saved result when generation ends.
  pair.querySelector('.actions')?.remove();
  const node = reply({ nickname, answer: '' }, avatar);
  const body = document.createElement('div');
  node.append(body);
  stale.replaceWith(node);
  pending = { pair, node, body };
  window.updateReply({ answer: '' });
};

window.startReply = (turn, avatar) => {
  window.clearReply();
  const pair = document.createElement('div');
  const node = reply({ nickname: turn.nickname, answer: '' }, avatar);
  const body = document.createElement('div');
  node.append(body);
  pair.append(questionBubble(turn), node);
  log.append(pair);
  pending = { pair, body };
  window.updateReply(turn);
  window.scrollTo(0, document.documentElement.scrollHeight);
};

// Draw in a 24 × 24 coordinate system centered on the nucleus.
function drawReplyIcon(ctx, time, spread, blend, colors) {
  const { sin, cos, PI } = Math;
  const mix = (a, b) => a + (b - a) * blend;
  function dot(x, y, radius, color, opacity) {
    ctx.globalAlpha = opacity;
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(x, y, radius, 0, 2 * PI);
    ctx.fill();
  }
  ctx.clearRect(-12, -12, 24, 24);
  colors.forEach((color, i) => {
    // Expand each curve from the moving dot of the same color.
    const pulse = (1 + cos(time * 5 - i * 1.25)) / 2;
    const dx = (i - 1) * 7, dy = 1.5 - 3 * pulse;
    if (spread < 1) {
      dot(dx, dy, (1.6 + .9 * pulse) * (1 - spread), color, (.45 + .55 * pulse) * (1 - spread));
    }
    if (!spread) return;
    const angle = i * PI / 3 + time * .19;
    const c = cos(angle), s = sin(angle);
    const amplitude = 6 + 1.45 * sin(2.5 * time + i);
    // Each point on an ellipse unfolds to the same fraction along a wave.
    function point(u) {
      const x = 10 * cos(2 * PI * u), y = 3.65 * sin(2 * PI * u);
      const v = 2 * u - 1;
      const wave = (1 - v * v) * sin(v * 5.5 - time * 4 + i * 1.15) * amplitude;
      return [dx * (1 - spread) + spread * mix(x * c - y * s, 10 * v),
        dy * (1 - spread) + spread * mix(x * s + y * c, wave)];
    }
    ctx.strokeStyle = color;
    ctx.globalAlpha = spread * mix(.43, .95 - i * .18);
    ctx.lineWidth = mix(.72, 1.28);
    ctx.beginPath();
    for (let j = 0; j <= 80; j++) ctx.lineTo(...point(j / 80));
    ctx.stroke();

    if (blend === 1) return;
    const phase = time * (2.25 + i * .28) + i * 2.1;
    const head = phase / (2 * PI) % 1;
    ctx.lineWidth = 1.05;
    for (let j = 16; j > 0; j--) {
      const u = head - j / 80;
      if (u < 0 && blend > 0) continue;
      ctx.globalAlpha = spread * (1 - j / 17) * (1 - blend);
      ctx.beginPath();
      ctx.moveTo(...point(u));
      ctx.lineTo(...point(u + 1 / 80));
      ctx.stroke();
    }
    const [x, y] = point(head);
    const radius = spread * (1.32 + .22 * sin(phase)) * (1 - blend);
    dot(x, y, radius * 1.75, color, .13 * (1 - blend));
    dot(x, y, radius, color, 1 - blend);
    dot(x - .24, y - .32, radius * .32, 'white', .75 * (1 - blend));
  });
  if (spread && blend < 1) {
    const radius = spread * (1.65 + .22 * sin(3 * time)) * (1 - blend);
    dot(0, 0, radius * 1.6, colors[0], .12);
    dot(0, 0, radius, colors[0], 1);
    dot(-.35, -.4, radius * .35, colors[1], .9);
  }
}

function replyStatus() {
  const status = document.createElement('p');
  status.className = 'reply-status';
  status.setAttribute('role', 'status');
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 96;
  canvas.setAttribute('aria-hidden', 'true');
  const labels = document.createElement('span');
  labels.className = 'reply-labels';
  const captions = ['准备中…', '思考中…', '生成中…'].map(text => {
    const caption = document.createElement('span');
    caption.textContent = text;
    labels.append(caption);
    return caption;
  });
  status.append(canvas, labels);
  const ctx = canvas.getContext('2d');
  ctx?.setTransform(4, 0, 0, 4, 48, 48);
  if (ctx) ctx.lineCap = 'round';
  else canvas.hidden = true;

  const dark = matchMedia('(prefers-color-scheme: dark)');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const lightColors = ['#0040c0', '#039fcf', '#6254e4'];
  const darkColors = ['#a8c5ff', '#66dffe', '#b0a2ff'];
  let expansion = 0, progress = 0, target, frame, previous, time = 0;
  const ease = t => t * t * (3 - 2 * t);
  function paint(now) {
    if (!ctx || !status.isConnected) return;
    const dt = Math.min(.05, Math.max(0, (now - previous) / 1000));
    previous = now;
    time += dt;
    // Keep expansion independent so a short thought can turn into a wave mid-transition.
    expansion = Math.max(0, Math.min(1, expansion + (target === null ? -dt : dt) / .55));
    if (target !== null) {
      const delta = target - progress;
      progress += Math.sign(delta) * Math.min(Math.abs(delta), dt / .85);
    }
    drawReplyIcon(ctx, time, ease(expansion), ease(progress), dark.matches ? darkColors : lightColors);
    if (!reduced.matches) frame = requestAnimationFrame(paint);
  }
  function refresh() {
    cancelAnimationFrame(frame);
    if (reduced.matches) {
      expansion = target === null ? 0 : 1;
      progress = target ?? 0;
    }
    previous = performance.now();
    paint(previous);
  }
  dark.addEventListener('change', refresh);
  reduced.addEventListener('change', refresh);
  return {
    element: status,
    update(turn) {
      const next = turn.answer ? 1 : turn.reasoning ? 0 : null;
      if (target === next) return;
      const initial = target === undefined;
      target = next;
      const active = next === null ? 0 : next + 1;
      captions.forEach((caption, i) => caption.setAttribute('aria-hidden', String(i !== active)));
      if (initial && next !== null) expansion = 1;
      if (initial || !expansion) progress = next ?? 0;
      if (initial || reduced.matches) refresh();
    },
    stop() {
      cancelAnimationFrame(frame);
      dark.removeEventListener('change', refresh);
      reduced.removeEventListener('change', refresh);
    }
  };
}

window.updateReply = turn => {
  if (!pending) return;
  const follow = atBottom();
  pending.panel = thinkingPanel(turn, pending.panel, true);
  if (pending.panel && !pending.panel.parentNode) pending.body.before(pending.panel);
  if (!pending.status) {
    pending.status = replyStatus();
    pending.body.after(pending.status.element);
    pending.text = '';
  }
  pending.status.update(turn);
  const answer = turn.answer || '';
  if (pending.text !== answer) {
    renderText(pending.body, answer);
    pending.text = answer;
  }
  if (follow) window.scrollTo(0, document.documentElement.scrollHeight);
};

window.renderChat = (turns, reset, avatars = {}) => {
  const follow = reset || !pending || atBottom();
  const previousPanel = reset ? undefined : pending?.panel;
  window.clearReply();
  if (reset) log.replaceChildren();
  for (const turn of turns) {
    const pair = turnPair(turn, avatars[turn.avatar], previousPanel);
    log.append(pair);
  }
  if (!follow) return;
  requestAnimationFrame(() => {
    if (preview.hidden) window.scrollTo(0, document.documentElement.scrollHeight);
    else scrollToLatest = true;
  });
};
