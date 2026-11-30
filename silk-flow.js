(() => {
  'use strict';

  if (!document.body || typeof window.requestAnimationFrame !== 'function') return;
  const canvas = document.createElement('canvas');
  canvas.className = 'silk-flow';
  canvas.setAttribute('aria-hidden', 'true');
  const context = canvas.getContext('2d', { alpha: true });
  if (!context) return;
  document.body.prepend(canvas);

  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const ribbons = [
    { y: .18, bend: .13, width: .25, phase: .2, green: [65, 150, 119] },
    { y: .40, bend: .15, width: .22, phase: 2.0, green: [95, 177, 143] },
    { y: .64, bend: .16, width: .26, phase: 3.7, green: [65, 154, 125] },
    { y: .88, bend: .13, width: .22, phase: 5.1, green: [120, 194, 156] }
  ];
  const folds = [
    { width: 1.65, alpha: .10, offset: 0 },
    { width: 1.30, alpha: .15, offset: 0 },
    { width: 1.00, alpha: .28, offset: 0 },
    { width: .65, alpha: .32, offset: -.015 },
    { width: .28, alpha: .30, offset: -.035 }
  ];
  let width = 0;
  let height = 0;
  let pixelRatio = 1;
  let frame = null;
  let previous = 0;
  let elapsed = 0;
  let lastPaint = -Infinity;
  let lastDrawScroll = NaN;
  let scrollFrame = null;

  function wavePath(ribbon, time, offset, documentOffset) {
    const start = -width * .15;
    const end = width * 1.15;
    const count = 18;
    const phase = time + ribbon.phase;
    const yAt = (x) => {
      const u = x / width;
      return documentOffset + height * (ribbon.y + offset +
        ribbon.bend * Math.sin(u * 3.15 + phase) +
        .045 * Math.sin(u * 6.0 - phase * 2 + ribbon.phase));
    };
    context.beginPath();
    context.moveTo(start, yAt(start));
    for (let i = 1; i <= count; i += 1) {
      const x = start + (end - start) * i / count;
      const nextX = Math.min(start + (end - start) * (i + .5) / count, end);
      context.quadraticCurveTo(x, yAt(x), nextX, yAt(nextX));
    }
  }

  function draw() {
    if (!width || !height) return;
    context.setTransform(pixelRatio, 0, 0, pixelRatio, 0, 0);
    context.clearRect(0, 0, width, height);
    context.lineCap = 'round';
    context.lineJoin = 'round';
    // The ribbons live in document space: scrolling moves the same folds with
    // the content. Repeating the pattern outside the viewport keeps one small
    // canvas continuous across an arbitrarily long page without hard seams.
    const scroll = window.scrollY;
    lastDrawScroll = scroll;
    const period = height * 1.2;
    const firstTile = Math.floor((scroll - height * 1.5) / period);
    const lastTile = Math.ceil((scroll + height * 1.5) / period);
    const time = elapsed * (Math.PI * 2 / 18);
    for (let tile = firstTile; tile <= lastTile; tile += 1) {
      const documentOffset = tile * period - scroll;
      ribbons.forEach((ribbon) => {
        const center = documentOffset + ribbon.y * height;
        const extent = height * (ribbon.bend + .045 + ribbon.width * 1.65 / 2 + .035);
        if (center + extent < 0 || center - extent > height) return;
        const [r, g, b] = ribbon.green;
        const sheen = context.createLinearGradient(0, 0, width, 0);
        sheen.addColorStop(0, `rgba(${r},${g},${b},.02)`);
        sheen.addColorStop(.27, `rgba(${r},${g},${b},.21)`);
        sheen.addColorStop(.56, 'rgba(220,250,221,.22)');
        sheen.addColorStop(.8, `rgba(${r},${g},${b},.19)`);
        sheen.addColorStop(1, `rgba(${r},${g},${b},.02)`);
        folds.forEach((fold) => {
          wavePath(ribbon, time, fold.offset, documentOffset);
          context.globalAlpha = fold.alpha;
          context.lineWidth = Math.max(12, height * ribbon.width * fold.width);
          context.strokeStyle = sheen;
          context.stroke();
        });
      });
    }
    context.globalAlpha = 1;
  }

  function sizeCanvas() {
    const nextWidth = Math.max(1, Math.round(window.innerWidth));
    const nextHeight = Math.max(1, Math.round(window.innerHeight));
    // Keep memory and repaint costs bounded even on large or high-DPI displays.
    const nextRatio = Math.min(window.devicePixelRatio || 1, 1.15, Math.sqrt(1100000 / (nextWidth * nextHeight)));
    if (nextWidth === width && nextHeight === height && nextRatio === pixelRatio) return;
    width = nextWidth;
    height = nextHeight;
    pixelRatio = nextRatio;
    canvas.width = Math.max(1, Math.round(width * pixelRatio));
    canvas.height = Math.max(1, Math.round(height * pixelRatio));
    draw();
  }

  function tick(now) {
    frame = null;
    if (document.hidden || reducedMotion.matches) {
      previous = 0;
      return;
    }
    if (!previous) previous = now;
    elapsed += Math.min((now - previous) / 1000, .1);
    previous = now;
    // Match each scroll frame to avoid the background lagging behind content.
    if (window.scrollY !== lastDrawScroll || now - lastPaint >= 1000 / 24) {
      draw();
      lastPaint = now;
    }
    frame = window.requestAnimationFrame(tick);
  }

  function update() {
    if (frame !== null) window.cancelAnimationFrame(frame);
    frame = null;
    previous = 0;
    if (!document.hidden && !reducedMotion.matches) frame = window.requestAnimationFrame(tick);
    else if (reducedMotion.matches) draw();
  }

  window.addEventListener('scroll', () => {
    if (!reducedMotion.matches || document.hidden || scrollFrame !== null) return;
    scrollFrame = window.requestAnimationFrame(() => {
      scrollFrame = null;
      draw();
    });
  }, { passive: true });
  window.addEventListener('resize', sizeCanvas, { passive: true });
  document.addEventListener('visibilitychange', update);
  if (typeof reducedMotion.addEventListener === 'function') reducedMotion.addEventListener('change', update);
  sizeCanvas();
  update();
})();
