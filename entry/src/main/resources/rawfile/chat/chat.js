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

function thinkingPanel(text) {
  const panel = document.createElement('details');
  panel.thoughts = text;
  panel.className = 'thinking';
  const summary = document.createElement('summary');
  summary.textContent = '思考过程';
  panel.append(summary);
  panel.addEventListener('toggle', () => {
    if (!panel.open || panel.childElementCount > 1) return;
    const content = document.createElement('div');
    renderText(content, panel.thoughts);
    panel.append(content);
  });
  return panel;
}

function reply(turn, avatarData) {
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
  if (turn.reasoning) node.prepend(thinkingPanel(turn.reasoning));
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

function turnPair(turn, avatarData) {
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
  pair.append(reply(turn, avatarData), actions);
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
  const expanded = pending?.panel?.open;
  window.clearReply();
  const pair = turnPair(turn, avatar);
  document.getElementById('turn-' + turn.seq)?.replaceWith(pair);
  const panel = pair.querySelector('details.thinking');
  if (expanded && panel) panel.open = true;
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

window.updateReply = ({ answer, reasoning }) => {
  if (!pending) return;
  const follow = atBottom();
  if (reasoning && !pending.panel) {
    pending.panel = thinkingPanel(reasoning);
    pending.body.before(pending.panel);
  }
  const panel = pending.panel;
  if (panel && panel.thoughts !== reasoning) {
    panel.thoughts = reasoning;
    if (panel.open && panel.childElementCount > 1) renderText(panel.lastElementChild, reasoning);
    else panel.querySelector('div')?.remove();
  }
  const text = answer || (reasoning ? '思考中…' : '生成中…');
  if (pending.text !== text) {
    renderText(pending.body, text);
    pending.text = text;
  }
  if (follow) window.scrollTo(0, document.documentElement.scrollHeight);
};

window.renderChat = (turns, reset, avatars = {}) => {
  const follow = reset || !pending || atBottom();
  const expanded = !reset && pending?.panel?.open;
  window.clearReply();
  if (reset) log.replaceChildren();
  for (const turn of turns) {
    const pair = turnPair(turn, avatars[turn.avatar]);
    log.append(pair);
    const panel = pair.querySelector('details.thinking');
    if (expanded && panel) panel.open = true;
  }
  if (!follow) return;
  requestAnimationFrame(() => {
    if (preview.hidden) window.scrollTo(0, document.documentElement.scrollHeight);
    else scrollToLatest = true;
  });
};
