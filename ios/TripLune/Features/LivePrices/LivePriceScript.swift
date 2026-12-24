import Foundation

/// Runs in an isolated JavaScript world (page scripts can't see or change it) when the user reads prices.
/// It returns the visible result "cards" that contain a price: their text, accessibility label, link, first image and
/// any struck-through ("was") prices. Headers, navigation, footers, dialogs and form fields are skipped, so account
/// names, search inputs and payment fields are never read. Nothing is clicked, typed or submitted.
enum LivePriceScript {
    static let source = #"""
    const PRICE = /(US\$|C\$|A\$|NZ\$|R\$|€|£|\$|¥|₹|\b(EUR|GBP|USD|JPY|CHF|CAD|AUD|SEK|NOK|DKK|PLN|MXN|BRL)\b)\s?\d|\d[\d.,   ]*\s?(€|£|\$|¥|\b(EUR|GBP|USD|JPY|CHF|CAD|AUD|euros?|pounds?|dollars?|libras?|dólares?)\b)/i;
    const PRICE_G = new RegExp(PRICE.source, 'gi');
    const SKIP = 'header, nav, footer, form, input, textarea, select, [role="navigation"], [role="banner"], [role="dialog"], [role="search"], [aria-modal="true"], [contenteditable="true"]';
    const visible = (el) => {
      const r = el.getBoundingClientRect();
      if (r.width < 60 || r.height < 18) return false;
      const s = getComputedStyle(el);
      return s.visibility !== 'hidden' && s.display !== 'none' && Number(s.opacity) > 0.05;
    };
    const priceCount = (t) => (t.match(PRICE_G) || []).length;

    // 1. Elements that show a price (short text nodes) or describe one in their accessibility label.
    const seeds = new Set();
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const t = walker.currentNode.nodeValue;
      if (t && t.length < 80 && PRICE.test(t) && walker.currentNode.parentElement) seeds.add(walker.currentNode.parentElement);
    }
    document.querySelectorAll('[aria-label]').forEach((el) => {
      const a = el.getAttribute('aria-label');
      if (a && a.length < 700 && PRICE.test(a)) seeds.add(el);
    });

    // 2. Find each one's result card. Results are repeated siblings: a card is the highest ancestor (still the size of
    //    one result) whose parent has at least one other child showing a price. A lone result grows to its container.
    const seedList = [...seeds].filter((s) => !s.closest(SKIP));
    const marked = new Set();
    for (const s of seedList) {
      for (let e = s; e && e !== document.body && !marked.has(e); e = e.parentElement) marked.add(e);
    }
    const pricedChildren = (p) => {
      let n = 0;
      for (const c of p.children) if (marked.has(c) && ++n >= 2) break;
      return n;
    };
    // A results list: two or more priced children that each carry real content (not just a price line).
    const isList = (el) => {
      let n = 0;
      for (const c of el.children) if (marked.has(c) && (c.innerText || '').length >= 40 && ++n >= 2) return true;
      return false;
    };
    const cards = new Set();
    for (const seed of seedList) {
      let el = seed, card = null, lone = seed;
      while (el && el !== document.body && el.parentElement) {
        const text = el.innerText || '';
        if (text.length > 1600 || priceCount(text) > 6 || isList(el)) break;
        lone = el;
        if (pricedChildren(el.parentElement) >= 2) card = el;
        el = el.parentElement;
      }
      card = card || lone;
      if (visible(card)) cards.add(card);
    }
    // 3. Keep the outermost of nested cards, in reading order.
    const list = [...cards].filter((c) => ![...cards].some((o) => o !== c && o.contains(c)));
    list.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1));

    const clip = (s, n) => (s || '').replace(/[ \t]+/g, ' ').trim().slice(0, n);
    const items = list.slice(0, 120).map((card) => {
      const ariaEl = card.matches('[aria-label]') ? card : [...card.querySelectorAll('[aria-label]')].find((e) => PRICE.test(e.getAttribute('aria-label') || ''));
      const link = card.closest('a[href]') || card.querySelector('a[href]');
      const img = [...card.querySelectorAll('img')].find((i) => (i.currentSrc || i.src || '').startsWith('https://') && i.naturalWidth >= 80);
      const struck = [...card.querySelectorAll('del, s, strike, *')].filter((e) => {
        if (e.children.length > 0 || !PRICE.test(e.textContent || '')) return false;
        return ['DEL', 'S', 'STRIKE'].includes(e.tagName) || getComputedStyle(e).textDecorationLine.includes('line-through');
      }).slice(0, 6).map((e) => clip(e.textContent, 40));
      return {
        text: clip(card.innerText, 1500),
        aria: ariaEl ? clip(ariaEl.getAttribute('aria-label'), 700) : null,
        href: link ? link.href : null,
        image: img ? (img.currentSrc || img.src) : null,
        struck,
      };
    });
    return JSON.stringify({ url: location.href, title: document.title.slice(0, 200), items });
    """#
}
