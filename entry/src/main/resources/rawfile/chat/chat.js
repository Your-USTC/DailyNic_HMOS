'use strict';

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

function bubble(role, text, label = role === 'preview' ? '输入预览' : '我') {
  const node = document.createElement('article');
  node.className = role;
  node.setAttribute('aria-label', label);
  renderText(node, text);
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

function renderText(node, text) {
  try {
    node.innerHTML = md.render(text);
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

function reply(turn, avatarData, previousPanel) {
  const name = turn.nickname || 'AI 助手';
  const node = bubble('assistant', turn.answer, name);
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

function replyStatus() {
  const status = document.createElement('p');
  status.className = 'reply-status';
  status.setAttribute('role', 'status');
  status.append(document.createElement('span'));
  for (let i = 0; i < 3; i++) status.append(document.createElement('i'));
  return status;
}

window.updateReply = turn => {
  if (!pending) return;
  const follow = atBottom();
  pending.panel = thinkingPanel(turn, pending.panel, true);
  if (pending.panel && !pending.panel.parentNode) pending.body.before(pending.panel);
  if (!turn.answer) {
    if (!pending.status) {
      pending.status = replyStatus();
      pending.body.replaceChildren(pending.status);
      pending.text = '';
    }
    const label = pending.status.firstElementChild;
    const text = turn.reasoning ? '思考中' : '生成中';
    if (label.textContent !== text) label.textContent = text;
  } else if (pending.text !== turn.answer) {
    renderText(pending.body, turn.answer);
    pending.status = undefined;
    pending.text = turn.answer;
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
