(() => {
  'use strict';

  const root = document.documentElement;
  const revealTargets = Array.from(document.querySelectorAll('[data-reveal]'));
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

  // Content stays visible without JS. Reduced-motion users see it immediately.
  const showAll = () => revealTargets.forEach((element) => element.classList.add('is-visible'));
  if (reducedMotion.matches || !('IntersectionObserver' in window)) {
    showAll();
  } else {
    const observer = new IntersectionObserver((entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          observer.unobserve(entry.target);
        }
      }
    }, { threshold: 0.08, rootMargin: '0px 0px -3% 0px' });
    root.classList.add('has-reveal');
    revealTargets.forEach((element) => observer.observe(element));
    if (typeof reducedMotion.addEventListener === 'function') {
      reducedMotion.addEventListener('change', (event) => {
        if (event.matches) {
          observer.disconnect();
          showAll();
        }
      });
    }
  }

  const buttons = Array.from(document.querySelectorAll('[data-story]'));
  const scenes = Array.from(document.querySelectorAll('[data-scene]'));
  const validButtons = buttons.filter((button) => scenes.some((scene) => scene.dataset.scene === button.dataset.story));
  if (validButtons.length) {
    const selectStory = (value) => {
      // Unknown values must never make every scene inaccessible.
      if (!scenes.some((scene) => scene.dataset.scene === value)) return;
      validButtons.forEach((button) => {
        const selected = button.dataset.story === value;
        button.setAttribute('aria-pressed', String(selected));
        button.classList.toggle('active', selected);
        if (button.parentElement) button.parentElement.classList.toggle('active', selected);
      });
      scenes.forEach((scene) => {
        const selected = scene.dataset.scene === value;
        scene.classList.toggle('active', selected);
        scene.setAttribute('aria-hidden', String(!selected));
        // Prevent off-screen scenes from exposing focusable descendants.
        scene.inert = !selected;
      });
    };

    const initiallySelected = validButtons.find((button) => button.getAttribute('aria-pressed') === 'true') || validButtons[0];
    selectStory(initiallySelected.dataset.story);
    // hidden is used by the no-JS fallback; after enhancement CSS layers scenes.
    scenes.forEach((scene) => { scene.hidden = false; });
    const stages = new Set(scenes.map((scene) => scene.closest('.story-stage')).filter(Boolean));
    stages.forEach((stage) => stage.classList.add('scene-enhanced'));

    validButtons.forEach((button, index) => {
      button.addEventListener('click', () => selectStory(button.dataset.story));
      button.addEventListener('keydown', (event) => {
        if (event.key !== 'ArrowRight' && event.key !== 'ArrowLeft') return;
        event.preventDefault();
        const offset = event.key === 'ArrowRight' ? 1 : -1;
        const next = (index + offset + validButtons.length) % validButtons.length;
        validButtons[next].focus();
      });
    });
  }

  // Move a small number of decorative layers with the reader, keeping all
  // controls and the interactive demo in their normal coordinate space.
  if (typeof window.requestAnimationFrame === 'function') {
    const sections = Array.from(document.querySelectorAll('.story-section, .features-section, .privacy-section, .faq-section, .outro'));
    const flows = sections.map((section) => {
      return {
        section,
        headings: Array.from(section.querySelectorAll('.section-heading, .privacy-inner > h2, .faq-layout > div:first-child, .outro-inner > h2')),
        art: Array.from(section.querySelectorAll('.story-stage, .feature-art'))
      };
    });
    let scrollFrame = null;
    const paintPageFlow = () => {
      scrollFrame = null;
      if (reducedMotion.matches) return;
      const height = window.innerHeight || 1;
      // Read all geometry before changing any styles to avoid layout thrashing.
      const positions = flows.map((flow) => flow.section.getBoundingClientRect());
      flows.forEach((flow, index) => {
        const rect = positions[index];
        if (rect.bottom < -height * .25 || rect.top > height * 1.25) return;
        const progress = Math.max(-1, Math.min(1, (height / 2 - (rect.top + rect.height / 2)) / (height + rect.height / 2)));
        flow.headings.forEach((element) => { element.style.translate = `0 ${(progress * -8).toFixed(1)}px`; });
        flow.art.forEach((element) => { element.style.translate = `0 ${(progress * 14).toFixed(1)}px`; });
      });
    };
    const schedulePageFlow = () => {
      if (!reducedMotion.matches && scrollFrame === null) scrollFrame = window.requestAnimationFrame(paintPageFlow);
    };
    window.addEventListener('scroll', schedulePageFlow, { passive: true });
    window.addEventListener('resize', schedulePageFlow, { passive: true });
    if (typeof reducedMotion.addEventListener === 'function') reducedMotion.addEventListener('change', schedulePageFlow);
    schedulePageFlow();
  }

})();
