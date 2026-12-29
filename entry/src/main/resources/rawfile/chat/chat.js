'use strict';

const log = document.querySelector('main');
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

function bubble(role, text) {
  const node = document.createElement('article');
  node.className = role;
  node.setAttribute('aria-label', role === 'preview' ? '输入预览' : role === 'user' ? '我' : 'AI 助手');
  try {
    node.innerHTML = md.render(text);
  } catch {
    node.textContent = text;
  }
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

window.removeTurn = seq => document.getElementById('turn-' + seq)?.remove();

window.renderChat = (turns, reset) => {
  if (reset) log.replaceChildren();
  for (const turn of turns) {
    const pair = document.createElement('div');
    pair.id = 'turn-' + turn.seq;
    const actions = document.createElement('div');
    actions.className = 'actions';
    actions.append(actionButton('复制回答', 'copyAnswer', turn.seq),
      actionButton('创建新分支', 'branch', turn.seq),
      actionButton('删除本轮', 'delete', turn.seq));
    pair.append(bubble('user', turn.question), actionButton('复制问题', 'copyQuestion', turn.seq),
      bubble('assistant', turn.answer), actions);
    log.append(pair);
  }
  requestAnimationFrame(() => {
    if (preview.hidden) window.scrollTo(0, document.documentElement.scrollHeight);
    else scrollToLatest = true;
  });
};
