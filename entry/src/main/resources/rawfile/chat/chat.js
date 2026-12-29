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
  node.setAttribute('aria-label', role === 'user' ? '我' : 'AI 助手');
  try {
    node.innerHTML = md.render(text);
  } catch {
    node.textContent = text;
  }
  return node;
}

window.renderChat = (turns, reset) => {
  if (reset) log.replaceChildren();
  for (const turn of turns) {
    log.append(bubble('user', turn.question), bubble('assistant', turn.answer));
  }
  requestAnimationFrame(() => {
    window.scrollTo(0, document.documentElement.scrollHeight);
  });
};
