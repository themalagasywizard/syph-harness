// What the in-app browser reports for `inspect`. The Windows shell (desktop/main.cjs, INSPECT_JS) and the Mac shell
// (apple/macOS/Syph/Features/Browser) run this same script in the page. Keep them in step.
(() => {
  const qs = (s) => [...document.querySelectorAll(s)];
  const imgs = qs('img');
  const brokenImages = imgs.filter((i) => i.complete && i.naturalWidth === 0).map((i) => i.getAttribute('src') || '(no src)').slice(0, 12);
  const headings = qs('h1,h2,h3').map((h) => h.tagName + ': ' + (h.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 80)).filter(Boolean).slice(0, 20);
  const bodyCs = getComputedStyle(document.body);
  const h1 = document.querySelector('h1');
  const h1Cs = h1 ? getComputedStyle(h1) : null;
  const colors = new Set();
  for (const el of qs('body,header,nav,section,button,a,[class*="btn"],[class*="card"]').slice(0, 60)) {
    const cs = getComputedStyle(el);
    if (cs.backgroundColor && cs.backgroundColor !== 'rgba(0, 0, 0, 0)') colors.add(cs.backgroundColor);
    if (cs.color) colors.add(cs.color);
  }
  const interactive = qs('a[href],button,input,select,[role="tab"]').filter((el) => {
    const r = el.getBoundingClientRect();
    return r.width > 4 && r.height > 4;
  }).slice(0, 28).map((el) => {
    const id = el.id ? '#' + el.id : '';
    const text = (el.textContent || el.getAttribute('aria-label') || el.getAttribute('placeholder') || '').replace(/\s+/g, ' ').trim().slice(0, 48);
    return { tag: el.tagName.toLowerCase(), id, text };
  });
  return {
    title: document.title,
    url: location.href,
    viewport: { width: window.innerWidth, height: window.innerHeight },
    documentHeight: document.documentElement.scrollHeight,
    horizontalOverflow: document.documentElement.scrollWidth > window.innerWidth + 2,
    fonts: { body: bodyCs.fontFamily, h1: h1Cs ? h1Cs.fontFamily : null },
    paletteSample: [...colors].slice(0, 14),
    headings,
    imageCount: imgs.length,
    brokenImages,
    interactive,
  };
})()
