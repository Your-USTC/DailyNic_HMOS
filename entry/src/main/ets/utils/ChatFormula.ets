export class FormulaKey {
  label: string;
  tex: string;
  hint: string;

  markdown?: string;

  constructor(label: string, tex: string, hint: string, markdown?: string) {
    this.label = label;
    this.tex = tex;
    this.hint = hint;
    this.markdown = markdown;
  }
}

export class FormulaSection {
  title: string;
  columns: number;
  keys: FormulaKey[];

  constructor(title: string, columns: number, keys: FormulaKey[]) {
    this.title = title;
    this.columns = columns;
    this.keys = keys;
  }
}

// Vertical bars mark successive editable parts of a template.
const FRACTION = new FormulaKey('分数', '\\frac{|a|}{|b|}', 'a 改分子，b 改分母');
const ROOT = new FormulaKey('√', '\\sqrt{|x|}', 'x 改被开方数');
const SQUARE = new FormulaKey('x²', '{|x|}^{2}', 'x 改底数');
const POWER = new FormulaKey('xⁿ', '{|x|}^{|n|}', 'x 改底数，n 改指数');
const SUBSCRIPT = new FormulaKey('xₙ', '{|x|}_{|n|}', 'x 改变量，n 改下标');
const SUM = new FormulaKey('∑', '\\sum_{|i=1|}^{|n|} |i|', '依次填下限、上限和求和项');
const INTEGRAL = new FormulaKey('∫', '\\int_{|a|}^{|b|} |f(x)|\\,dx', '依次填下限、上限和被积函数');
const LIMIT = new FormulaKey('lim', '\\lim_{|x\\to 0|} |f(x)|', '依次填趋近条件和表达式');
const PI = new FormulaKey('π', '\\pi ', '常数 π，可直接使用');
const INFINITY = new FormulaKey('∞', '\\infty ', '用于极限或区间范围');
const PLUS_MINUS = new FormulaKey('±', '\\pm ', '两侧放数值或式子');
const NOT_EQUAL = new FormulaKey('≠', '\\ne ', '两边不相等');

export const FORMAT_SECTION = new FormulaSection('格式', 4, [
  new FormulaKey('公式', '', '插入一对公式定界符，已处于公式内时等于滚木'),
  new FormulaKey('\\', '\\', '反斜杠，接着键入命令名，如 alpha'),
  new FormulaKey('加粗', '\\boldsymbol{|x|}', '加粗文字或数学符号', '**|文字|**'),
  new FormulaKey('斜体', '\\mathit{|x|}', '将文字或变量设为斜体', '*|文字|*'),
  new FormulaKey('删除线', '\\cancel{|x|}', '划去文字，公式中用斜线消去', '~~|文字|~~'),
  new FormulaKey('代码', '\\mathtt{|x|}', '插入行内代码，公式中使用等宽字体', '`|代码|`'),
  new FormulaKey('编号', '\\text{|x|}', '插入有序列表项，行首以 1. 开头', '1. |列表项|'),
  new FormulaKey('分点', '\\text{|x|}', '插入无序列表项，行首以 - 开头', '- |列表项|'),
  new FormulaKey('下划线', '\\underline{|x|}', '在公式下方画线'),
  new FormulaKey('上划线', '\\overline{|x|}', '在公式上方画线'),
  new FormulaKey('方框', '\\boxed{|x|}', '用方框突出公式'),
  new FormulaKey('正体', '\\mathrm{|x|}', '将公式中的字母设为正体'),
  new FormulaKey('文字', '\\text{|x|}', 'x 改为按普通文字显示的内容'),
  new FormulaKey('空格', '\\quad ', '插入一个较宽的空格')
]);

export const FORMULA_SECTIONS: FormulaSection[] = [
  new FormulaSection('常用', 4, [
    FRACTION, ROOT, SQUARE, POWER, SUBSCRIPT, SUM, INTEGRAL, LIMIT,
    PI, INFINITY, PLUS_MINUS, NOT_EQUAL,
    new FormulaKey('⋯', '\\cdots ', '省略号，用于数列或连续运算'),
    new FormulaKey('…', '\\ldots ', '行内省略号，用于文字或下标'),
    new FormulaKey('⋮', '\\vdots ', '竖省略号，用于矩阵或行列式'),
    new FormulaKey('⋱', '\\ddots ', '斜省略号，用于矩阵对角线')
  ]),
  FORMAT_SECTION,
  new FormulaSection('结构', 4, [
    FRACTION,
    ROOT,
    new FormulaKey('ⁿ√', '\\sqrt[|n|]{|x|}', 'n 改根指数，x 改被开方数'),
    SQUARE,
    POWER,
    SUBSCRIPT,
    new FormulaKey('|x|', '\\lvert |x| \\rvert', 'x 改绝对值内的式'),
    new FormulaKey('( )', '\\left( |x| \\right)', 'x 改括号内的式'),
    new FormulaKey('⌊x⌋', '\\lfloor |x| \\rfloor', 'x 改取整内的式'),
    new FormulaKey('⌈x⌉', '\\lceil |x| \\rceil', 'x 改取整内的式'),
    new FormulaKey('组合', '\\binom{|n|}{|k|}', 'n 改总数，k 改选取数'),
    new FormulaKey('分段', '\\begin{cases}|x| & |x\\ge 0| \\\\ |-x| & |x<0|\\end{cases}', '按行填写两段的表达式和条件'),
    new FormulaKey('[ ]', '\\left[ |x| \\right]', 'x 改方括号内的式'),
    new FormulaKey('{ }', '\\left\\{ |x| \\right\\}', 'x 改花括号内的式'),
    new FormulaKey('大分数', '\\dfrac{|a|}{|b|}', 'a 改分子，b 改分母，行内也按大分数显示'),
    new FormulaKey('上括', '\\overbrace{|x|}', 'x 改被括住的式子'),
    new FormulaKey('下括', '\\underbrace{|x|}', 'x 改被括住的式子')
  ]),
  new FormulaSection('代数', 4, [
    SUM,
    new FormulaKey('∏', '\\prod_{|i=1|}^{|n|} |i|', '依次填下限、上限和连乘项'),
    new FormulaKey('矩阵', '\\begin{pmatrix}|a| & |b| \\\\ |c| & |d|\\end{pmatrix}', '按行填写四个元素'),
    new FormulaKey('范数', '\\lVert |x| \\rVert', 'x 改向量或表达式'),
    new FormulaKey('向量', '\\vec{|v|}', 'v 改向量名'),
    new FormulaKey('x̂', '\\hat{|x|}', 'x 改带帽变量'),
    new FormulaKey('x̄', '\\bar{|x|}', 'x 改平均值或共轭量'),
    new FormulaKey('ẋ', '\\dot{|x|}', 'x 改对时间求导的量'),
    new FormulaKey('x̃', '\\tilde{|x|}', 'x 改带波浪号的变量'),
    new FormulaKey('ẍ', '\\ddot{|x|}', 'x 改二阶导的变量'),
    new FormulaKey('AB→', '\\overrightarrow{|AB|}', 'AB 改向量两端的字母')
  ]),
  new FormulaSection('微积分', 4, [
    LIMIT,
    new FormulaKey('d/dx', '\\frac{d}{dx}|f(x)|', 'f(x) 改求导对象'),
    new FormulaKey('∂', '\\partial ', '常用作偏导符号'),
    new FormulaKey('∇', '\\nabla ', '梯度、散度或旋度算子'),
    INTEGRAL,
    new FormulaKey('∬', '\\iint_{|D|} |f(x,y)|\\,dA', '依次填积分区域和被积函数'),
    new FormulaKey('∮', '\\oint_{|C|} |f(z)|\\,dz', '依次填积分路径和被积式'),
    INFINITY
  ]),
  new FormulaSection('函数', 4, [
    new FormulaKey('sin', '\\sin(|x|)', '填写正弦函数的自变量'),
    new FormulaKey('cos', '\\cos(|x|)', '填写余弦函数的自变量'),
    new FormulaKey('tan', '\\tan(|x|)', '填写正切函数的自变量'),
    new FormulaKey('sin⁻¹', '\\arcsin(|x|)', '填写反正弦的自变量'),
    new FormulaKey('cos⁻¹', '\\arccos(|x|)', '填写反余弦的自变量'),
    new FormulaKey('tan⁻¹', '\\arctan(|x|)', '填写反正切的自变量'),
    new FormulaKey('ln', '\\ln(|x|)', '填写自然对数的真数'),
    new FormulaKey('log', '\\log_{|a|}(|x|)', 'a 改底数，x 改真数'),
    new FormulaKey('eˣ', 'e^{|x|}', 'x 改指数'),
    new FormulaKey('sinh', '\\sinh(|x|)', '填写双曲正弦的自变量'),
    new FormulaKey('cosh', '\\cosh(|x|)', '填写双曲余弦的自变量'),
    new FormulaKey('tanh', '\\tanh(|x|)', '填写双曲正切的自变量'),
    new FormulaKey('sec', '\\sec(|x|)', '填写正割的自变量'),
    new FormulaKey('csc', '\\csc(|x|)', '填写余割的自变量'),
    new FormulaKey('cot', '\\cot(|x|)', '填写余切的自变量'),
    new FormulaKey('exp', '\\exp(|x|)', '填写指数函数的自变量'),
    new FormulaKey('max', '\\max(|x|)', '填写取最大值的式子'),
    new FormulaKey('min', '\\min(|x|)', '填写取最小值的式子'),
    new FormulaKey('arg', '\\arg(|x|)', '填写辐角的自变量'),
    new FormulaKey('deg', '\\deg(|x|)', '填写角度值')
  ]),
  new FormulaSection('运算关系', 6, [
    PLUS_MINUS,
    new FormulaKey('×', '\\times ', '两侧放数值或式子'),
    new FormulaKey('÷', '\\div ', '左边被除数，右边除数'),
    new FormulaKey('·', '\\cdot ', '两侧放数值或式子'),
    new FormulaKey('∝', '\\propto ', '左边正比于右边'),
    new FormulaKey('≈', '\\approx ', '两边近似相等'),
    new FormulaKey('<', '< ', '左边小于右边'),
    new FormulaKey('>', '> ', '左边大于右边'),
    new FormulaKey('≤', '\\le ', '左边小于等于右边'),
    new FormulaKey('≥', '\\ge ', '左边大于等于右边'),
    NOT_EQUAL,
    new FormulaKey('≡', '\\equiv ', '两边恒等或同余'),
    new FormulaKey('≪', '\\ll ', '左边远小于右边'),
    new FormulaKey('≫', '\\gg ', '左边远大于右边'),
    new FormulaKey('⊥', '\\perp ', '两线或两面向量垂直'),
    new FormulaKey('∥', '\\parallel ', '两线或两面向量平行'),
    new FormulaKey('∠', '\\angle ', '表示角'),
    new FormulaKey('°', '^\\circ ', '度数符号')
  ]),
  new FormulaSection('集合', 6, [
    new FormulaKey('∈', '\\in ', '左边属于右边集合'),
    new FormulaKey('∉', '\\notin ', '左边不属于右边集合'),
    new FormulaKey('⊆', '\\subseteq ', '左边是右边的子集'),
    new FormulaKey('⊂', '\\subset ', '左边是右边的真子集'),
    new FormulaKey('⊃', '\\supset ', '左边真包含右边'),
    new FormulaKey('⊇', '\\supseteq ', '左边包含或等于右边'),
    new FormulaKey('∪', '\\cup ', '并集'),
    new FormulaKey('∩', '\\cap ', '交集'),
    new FormulaKey('∖', '\\setminus ', '左边集合去掉右边部分'),
    new FormulaKey('∅', '\\emptyset ', '空集'),
    new FormulaKey('ℕ', '\\mathbb{N}', '自然数集'),
    new FormulaKey('ℤ', '\\mathbb{Z}', '整数集'),
    new FormulaKey('ℚ', '\\mathbb{Q}', '有理数集'),
    new FormulaKey('ℝ', '\\mathbb{R}', '实数集'),
    new FormulaKey('ℂ', '\\mathbb{C}', '复数集')
  ]),
  new FormulaSection('逻辑箭头', 6, [
    new FormulaKey('→', '\\to ', '左边趋于或对应右边'),
    new FormulaKey('⇒', '\\Rightarrow ', '左边推出右边'),
    new FormulaKey('⇔', '\\Leftrightarrow ', '两边等价'),
    new FormulaKey('↔', '\\leftrightarrow ', '两边互相推出或双向对应'),
    new FormulaKey('↦', '\\mapsto ', '左边映射到右边'),
    new FormulaKey('∵', '\\because ', '因为'),
    new FormulaKey('∴', '\\therefore ', '所以'),
    new FormulaKey('∀', '\\forall ', '对任意元素'),
    new FormulaKey('∃', '\\exists ', '存在某个元素')
  ]),
  new FormulaSection('希腊字母', 6, [
    new FormulaKey('α', '\\alpha ', '常用作角度或参数'),
    new FormulaKey('β', '\\beta ', '常用作角度或参数'),
    new FormulaKey('γ', '\\gamma ', '常用作角度或参数'),
    new FormulaKey('δ', '\\delta ', '常表示微小增量'),
    new FormulaKey('ε', '\\varepsilon ', '常表示任意小数'),
    new FormulaKey('ζ', '\\zeta ', '常用作变量或参数'),
    new FormulaKey('η', '\\eta ', '常用作效率或参数'),
    new FormulaKey('θ', '\\theta ', '常用作角度或参数'),
    new FormulaKey('ι', '\\iota ', '常用作变量或参数'),
    new FormulaKey('κ', '\\kappa ', '常用作系数'),
    new FormulaKey('λ', '\\lambda ', '常用作参数或特征值'),
    new FormulaKey('μ', '\\mu ', '常用作均值或系数'),
    new FormulaKey('ν', '\\nu ', '常用作频率或参数'),
    new FormulaKey('ξ', '\\xi ', '常用作变量或参数'),
    new FormulaKey('ο', '\\omicron ', '常用作变量或参数'),
    PI,
    new FormulaKey('ρ', '\\rho ', '常用作密度或相关系数'),
    new FormulaKey('σ', '\\sigma ', '常用作标准差'),
    new FormulaKey('τ', '\\tau ', '常用作时间常数'),
    new FormulaKey('υ', '\\upsilon ', '常用作变量或参数'),
    new FormulaKey('φ', '\\varphi ', '常用作角度或函数'),
    new FormulaKey('χ', '\\chi ', '常用作卡方或变量'),
    new FormulaKey('ψ', '\\psi ', '常用作波函数或角度'),
    new FormulaKey('ω', '\\omega ', '常用作角频率'),
    new FormulaKey('Γ', '\\Gamma ', '常用作伽马函数'),
    new FormulaKey('Δ', '\\Delta ', '常表示增量'),
    new FormulaKey('Θ', '\\Theta ', '常用作角度或参数'),
    new FormulaKey('Λ', '\\Lambda ', '常用作参数或宇宙常数'),
    new FormulaKey('Ξ', '\\Xi ', '常用作变量或参数'),
    new FormulaKey('Π', '\\Pi ', '常用作连乘积记号'),
    new FormulaKey('Σ', '\\Sigma ', '常表示求和或集合'),
    new FormulaKey('Υ', '\\Upsilon ', '常用作变量或参数'),
    new FormulaKey('Φ', '\\Phi ', '常用作磁通量或势函数'),
    new FormulaKey('Ψ', '\\Psi ', '常用作波函数'),
    new FormulaKey('Ω', '\\Omega ', '常用作单位或集合')
  ])
];

export interface FormulaRange {
  start: number;
  end: number;
}

export interface FormulaEdit extends FormulaRange {
  text: string;
  remaining: FormulaRange[];
}

// Match a complete pair before testing containment, so a selection spanning
// two formulas cannot be mistaken for the contents of one.
interface FormulaBounds extends FormulaRange {
  after: number;
}

export function formulaAt(text: string, start: number, end: number): FormulaBounds | undefined {
  const tokens = /\\\\|\\\$|\\[()[\]]|\$\$?|\n/g;
  let close = '';
  let from = 0;
  let match = tokens.exec(text);
  while (match) {
    const token = match[0];
    if (close && token === close) {
      if ((from <= start && end <= match.index) ||
        (start === from - close.length && end === tokens.lastIndex)) {
        return { start: from, end: match.index, after: tokens.lastIndex };
      }
      close = '';
    } else if (close && token === '\\\\' && text.startsWith(close, match.index + 1)) {
      // A lone backslash right before the closing delimiter must not swallow it.
      const index = match.index + 1;
      if ((from <= start && end <= index) ||
        (start === from - close.length && end === index + close.length)) {
        return { start: from, end: index, after: index + close.length };
      }
      close = '';
    } else if (token === '\n' && (close === '$' || close === '\\)')) {
      close = '';
    } else if (!close) {
      if (match.index > start) break;
      if (token === '\\(') close = '\\)';
      if (token === '\\[') close = '\\]';
      if (token.startsWith('$') && !/[0-9]/.test(text.charAt(match.index - 1))) close = token;
      from = tokens.lastIndex;
    }
    match = tokens.exec(text);
  }
  return undefined;
}

export function insertFormula(text: string, start: number, end: number, tex: string, markdown?: string): FormulaEdit {
  const left = Math.max(0, Math.min(start, end, text.length));
  const right = Math.min(text.length, Math.max(start, end, 0));
  const formula = formulaAt(text, left, right);
  const from = formula ? Math.max(left, formula.start) : left;
  const to = formula ? Math.min(right, formula.end) : right;
  const selected = text.slice(from, to);
  const wrapMath = !formula && !markdown;
  const parts = (!formula && markdown ? markdown : tex).split('|');
  let result = text.slice(0, from) + (wrapMath ? '\\(' : '') + parts[0];
  const fields: FormulaRange[] = [];
  for (let i = 1; i < parts.length; i += 2) {
    const offset = result.length;
    const filled = i === 1 && selected.length > 0;
    result += filled ? selected : parts[i];
    fields.push({ start: offset, end: result.length });
    result += parts[i + 1];
  }
  // A dollar delimiter must directly follow a non-space character.
  if (formula && to === formula.end && text[to] === '$') result = result.trimEnd();
  const first = fields.shift();
  return {
    text: result + (wrapMath ? '\\)' : '') + text.slice(to),
    start: first?.start ?? result.length,
    end: first?.end ?? result.length,
    remaining: fields
  };
}

// Subsequent placeholders follow the edited field. Keep only those still
// in the unchanged suffix, including when a nested template is inserted.
export function shiftFields(before: string, after: string, fields: FormulaRange[]): FormulaRange[] {
  const delta = after.length - before.length;
  const remaining: FormulaRange[] = [];
  for (const field of fields) {
    const start = field.start + delta;
    if (start >= 0 && before.slice(field.start) === after.slice(start)) {
      remaining.push({ start: start, end: field.end + delta });
    }
  }
  return remaining;
}
