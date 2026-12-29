'use strict';

// Only the built-in templates are passed here. Keep the draft out of the icon cache.
(() => {
  let current;
  window.prepareFormulaIcons = async (id, templates, dark, columns) => {
    const job = current = { id, images: null };
    const sheet = document.createElement('div');
    sheet.style.cssText = 'position:fixed;left:-10000px;top:0;visibility:hidden;font-size:32px;line-height:1';
    sheet.style.color = dark ? '#f5f5f5' : '#182431';
    const accent = dark ? '#9ebeff' : '#2459ca';
    try {
      const cells = templates.map(template => {
        const cell = document.createElement('div');
        cell.style.width = 'max-content';
        const math = template.replace(/\|([^|]+)\|/g, (_, field) => '\\textcolor{' + accent + '}{' + field + '}');
        katex.render(math, cell, { output: 'html', displayMode: true, trust: false });
        sheet.append(cell);
        // Zero-height inline boxes expose the baseline even in nested scripts.
        const walker = document.createTreeWalker(cell, NodeFilter.SHOW_TEXT);
        const runs = [];
        while (walker.nextNode()) {
          const text = walker.currentNode;
          if (text.data.replace(/[\s\u200b]/g, '')) runs.push(text);
        }
        for (const text of runs) {
          const marker = document.createElement('i');
          marker.style.cssText = 'display:inline-block;width:0;height:0;vertical-align:baseline';
          text.before(marker);
        }
        return { cell, runs };
      });
      document.body.append(sheet);
      sheet.getBoundingClientRect();
      await document.fonts.ready;
      if (current === job) job.images = cells.map(c => paint(c, columns === 4 ? 62 : 38));
    } catch (error) {
      console.warn('Formula icons', error);
      job.images = [];
    } finally {
      sheet.remove();
    }
  };
  window.readFormulaIcons = id => current?.id === id ? current.images : null;

  function paint({ cell, runs }, width) {
    const canvas = document.createElement('canvas');
    canvas.width = width * 3;
    canvas.height = 120;
    const ctx = canvas.getContext('2d');
    const box = cell.querySelector('.katex-html').getBoundingClientRect();
    const scale = Math.min(1.65, (canvas.width - 10) / box.width, 108 / box.height);
    ctx.translate(canvas.width / 2, 60);
    ctx.scale(scale, scale);
    ctx.translate(-box.x - box.width / 2, -box.y - box.height / 2);
    for (const text of runs) {
      const style = getComputedStyle(text.parentElement);
      const pos = text.previousSibling.getBoundingClientRect();
      ctx.font = [style.fontStyle, style.fontWeight, style.fontSize, style.fontFamily].join(' ');
      ctx.fillStyle = style.color;
      ctx.fillText(text.data, pos.x, pos.y);
    }
    for (const line of cell.querySelectorAll('.frac-line,.overline-line')) {
      const rect = line.getBoundingClientRect();
      ctx.fillStyle = getComputedStyle(line).color;
      ctx.fillRect(rect.x, rect.y, rect.width, rect.height);
    }
    // KaTeX draws radicals and vector accents as clipped SVG paths.
    for (const svg of cell.querySelectorAll('svg')) {
      const clip = svg.parentElement.getBoundingClientRect();
      ctx.save();
      ctx.beginPath();
      ctx.rect(clip.x, clip.y, clip.width, clip.height);
      ctx.clip();
      const m = svg.getScreenCTM();
      ctx.transform(m.a, m.b, m.c, m.d, m.e, m.f);
      ctx.fillStyle = getComputedStyle(svg).color;
      for (const path of svg.querySelectorAll('path')) ctx.fill(new Path2D(path.getAttribute('d')));
      ctx.restore();
    }
    return canvas.toDataURL('image/png');
  }
})();
