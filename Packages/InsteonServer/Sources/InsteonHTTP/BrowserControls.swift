/// Browser controls and live cache updates; the Swift forms work without scripting.
enum BrowserControls {
  static let source = #"""
  (() => {
    \#(LiveLink.source)
    if (!window.fetch || !window.FormData || !window.URLSearchParams) return;

    const message = (card, text, error = false) => {
      const feedback = card.querySelector('[data-feedback]');
      if (!feedback) return;
      const node = document.createElement('p');
      node.setAttribute('role', error ? 'alert' : 'status');
      if (error) node.className = 'error';
      node.textContent = text;
      feedback.replaceChildren(node);
    };
    const status = text => {
      const node = document.getElementById('live-updates');
      if (node) node.textContent = text;
    };
    const hubStatus = text => {
      const node = document.getElementById('hub-status');
      if (node) node.textContent = text;
    };
    const parseCard = async (response, id) => {
      if (!(response.headers.get('Content-Type') || '').startsWith('text/html')) throw new Error('Unexpected response');
      const template = document.createElement('template');
      template.innerHTML = await response.text();
      const card = template.content.firstElementChild;
      if (template.content.childElementCount !== 1 || !card.matches('article[data-device-card]') ||
          card.id !== id || card.querySelector('script,iframe,object,embed')) throw new Error('Unexpected fragment');
      return card;
    };
    // Puts a card under the heading it names, making or dropping headings as needed.
    const file = card => {
      const list = document.querySelector('main.devices');
      if (!list) return false;
      const { heading, order } = card.dataset;
      const old = card.parentElement?.closest('section');
      if (old?.dataset.order === order) return false;
      const sections = Array.from(list.querySelectorAll('section'));
      let section = sections.find(node => node.dataset.order === order);
      if (!section) {
        section = document.createElement('section');
        section.dataset.order = order;
        const title = document.createElement('h2');
        title.textContent = heading;
        section.append(title);
        list.insertBefore(section, sections.find(node => node.dataset.order > order) || null);
      }
      section.append(card);
      if (old && !old.querySelector('article[data-device-card]')) old.remove();
      return Boolean(old);
    };
    // The control a person is on, by what it says: cards gain and lose controls.
    const controlName = element => element.matches('summary') ? 'summary' : element.matches('a') ? 'a|' + element.getAttribute('href') :
      element.closest('form')?.querySelector('button')?.textContent + '|' + (element.name || '');
    const install = (card, replacement, rememberedFocus = null, preserveFeedback = false) => {
      const x = window.scrollX, y = window.scrollY;
      if (card) {
        const oldLevel = card.querySelector('input[name="levelPercent"]');
        const newLevel = replacement.querySelector('input[name="levelPercent"]');
        if (oldLevel && newLevel) newLevel.value = oldLevel.value;
        // Keep what a person is typing: a name or room not yet saved, and the open panel.
        for (const field of ['name', 'room']) {
          const old = card.querySelector('input[name="' + field + '"]');
          const next = replacement.querySelector('input[name="' + field + '"]');
          if (old && next && old.value !== old.defaultValue) next.value = old.value;
        }
        const panel = replacement.querySelector('details');
        if (panel && card.querySelector('details')?.open) panel.open = true;
        if (preserveFeedback) {
          const feedback = card.querySelector('[data-feedback]');
          const target = replacement.querySelector('[data-feedback]');
          if (feedback && target) target.replaceChildren(...Array.from(feedback.childNodes).map(node => node.cloneNode(true)));
        }
        const focus = card.contains(document.activeElement) ? document.activeElement :
          document.activeElement === document.body ? rememberedFocus : null;
        const focused = focus ? controlName(focus) : null;
        card.replaceWith(replacement);
        const moved = file(replacement);
        if (focused) {
          const next = Array.from(replacement.querySelectorAll('a, summary, input:not([type="hidden"]), button'))
            .find(element => controlName(element) === focused);
          next?.focus({ preventScroll: true });
          // A control inside a closed More can't take focus.
          if (moved && next && document.activeElement !== next) replacement.querySelector('summary')?.focus({ preventScroll: true });
        }
        window.scrollTo(x, y);
        // The row a person was using follows them to its new heading.
        if (moved && focused) replacement.scrollIntoView({ block: 'nearest' });
        return;
      } else {
        document.querySelector('[data-empty-devices]')?.remove();
        file(replacement);
      }
      window.scrollTo(x, y);
    };

    // Queue and coalesce safe cache reads. Hardware POSTs are never retried.
    const queue = new Set();
    const validAddress = isDeviceAddress;
    let reading = false, listNeeded = false, retryTimer = 0, retryDelay = 500;
    let active = true, generation = 0, authenticationRequired = false, connected = false;
    let cacheController = null, cacheTimeout = 0;
    const liveSupported = Boolean(window.EventSource && window.AbortController);
    const readCache = url => {
      clearTimeout(cacheTimeout);
      cacheController = new AbortController();
      const controller = cacheController;
      cacheTimeout = setTimeout(() => controller.abort(), 10000);
      return fetch(url, { credentials: 'same-origin', redirect: 'error', cache: 'no-store', signal: controller.signal });
    };
    const authenticate = () => {
      authenticationRequired = true;
      live.stop();
      queue.clear();
      listNeeded = false;
      clearTimeout(retryTimer);
      retryTimer = 0;
      cacheController?.abort();
      status('Authentication is required. Reload this page to sign in.');
    };
    const retry = () => {
      if (retryTimer || !active || authenticationRequired) return;
      retryTimer = setTimeout(() => { retryTimer = 0; drain(); }, retryDelay);
      retryDelay = Math.min(retryDelay * 2, 10000);
    };
    const drain = async () => {
      if (!liveSupported || reading || retryTimer || !active || authenticationRequired) return;
      reading = true;
      const epoch = generation;
      try {
        if (listNeeded) {
          listNeeded = false;
          try {
            const response = await readCache('/api/v1/devices');
            if (!active || epoch !== generation) return;
            if (response.status === 401) { authenticate(); return; }
            if (!response.ok) throw new Error('Cache unavailable');
            const list = await response.json();
            if (list.version !== 1 || !Array.isArray(list.devices)) throw new Error('Unexpected list');
            if (!active || epoch !== generation) return;
            list.devices.forEach(device => { if (validAddress(device.address)) queue.add(device.address.toUpperCase()); });
          } catch (error) {
            listNeeded = true;
            throw error;
          }
        }
        while (active && epoch === generation && queue.size) {
          const address = Array.from(queue).find(value => document.getElementById('device-' + value)?.dataset.pending !== 'true');
          if (!address) break;
          queue.delete(address);
          const id = 'device-' + address;
          const original = document.getElementById(id);
          try {
            const response = await readCache('/devices/' + encodeURIComponent(address));
            if (!active || epoch !== generation) return;
            if (response.status === 401) { authenticate(); return; }
            const current = document.getElementById(id);
            if (!active || epoch !== generation) return;
            if (current !== original || current?.dataset.pending === 'true') { queue.add(address); continue; }
            if (response.status === 404) {
              if (current) message(current, 'This device is unavailable. Refresh the page.', true);
              continue;
            }
            if (!response.ok) throw new Error('Cache unavailable');
            const replacement = await parseCard(response, id);
            // A local command can finish while response.text() is awaiting the body.
            if (!active || epoch !== generation) return;
            if (document.getElementById(id) !== original || original?.dataset.pending === 'true') { queue.add(address); continue; }
            install(original, replacement, null, true);
          } catch (error) {
            queue.add(address);
            throw error;
          }
        }
        retryDelay = 500;
        if (connected) status('Live updates connected.');
      } catch {
        if (active && epoch === generation && !authenticationRequired) {
          status('Live updates temporarily unavailable. Retrying…');
          retry();
        }
      } finally {
        clearTimeout(cacheTimeout);
        cacheController = null;
        reading = false;
        // A cached-page restore may have queued a resync while this old read was active.
        if (listNeeded && !retryTimer && active && !authenticationRequired) Promise.resolve().then(drain);
      }
    };
    const synchronize = () => {
      if (!liveSupported || authenticationRequired) return;
      listNeeded = true;
      if (reading) cacheController?.abort();
      clearTimeout(retryTimer);
      retryTimer = 0;
      retryDelay = 500;
      drain();
    };
    const liveStatus = {
      connecting: 'Connecting live updates…',
      connected: 'Live updates connected.',
      paused: 'Live updates paused. Displayed values may be stale.',
      reconnecting: 'Live updates paused. Reconnecting… Displayed values may be stale.'
    };
    // A closed stream can't say why. A 401 on the cache read shows the sign-in message.
    const checkAuthentication = async () => {
      try {
        const response = await fetch('/api/v1/devices', { credentials: 'same-origin', redirect: 'error', cache: 'no-store' });
        if (response.status === 401) authenticate();
      } catch { /* The stream's backoff reports unreachable servers. */ }
    };
    const live = createLiveLink({
      open: lastEventId => new EventSource('/api/v1/events' + (lastEventId ? '?lastEventId=' + encodeURIComponent(lastEventId) : '')),
      schedule: (callback, delay) => setTimeout(callback, delay),
      cancel: timer => clearTimeout(timer),
      onState: state => { connected = state === 'connected'; status(liveStatus[state]); },
      // A first connection refreshes the cards and their form keys. A resumed stream keeps them: the
      // server replays what was missed, or says so with a gap.
      onOpen: resumed => { if (!resumed) synchronize(); },
      onClosed: () => { if (!authenticationRequired) checkAuthentication(); },
      onMessage: data => {
        if (!active) return;
        const frame = interpretFrame(data);
        if (frame.action === 'hubAway') { hubStatus(frame.message); return; }
        if (frame.action === 'synchronize') { synchronize(); return; }
        if (frame.action === 'reconnected') { hubStatus(''); synchronize(); return; }
        if (frame.action !== 'refreshCard') return;
        queue.add(frame.address);
        drain();
      }
    });
    const connect = () => {
      if (!liveSupported) { status('Live updates are unavailable in this browser. Use Refresh page.'); return; }
      if (!active || authenticationRequired) return;
      live.start();
    };

    document.addEventListener('submit', async event => {
      const form = event.target;
      if (!(form instanceof HTMLFormElement)) return;
      const card = form.closest('article[data-device-card]');
      if (!card) return;
      event.preventDefault();
      if (card.dataset.pending === 'true') return;
      if (authenticationRequired) { message(card, 'Authentication is required. Reload this page to sign in.', true); return; }

      const body = new URLSearchParams(new FormData(form));
      const buttons = Array.from(card.querySelectorAll('button')).map(button => [button, button.disabled]);
      const focus = card.contains(document.activeElement) ? document.activeElement : null;
      card.dataset.pending = 'true';
      card.setAttribute('aria-busy', 'true');
      buttons.forEach(([button]) => { button.disabled = true; });
      const naming = form.getAttribute('action').endsWith('/label');
      message(card, 'Working…');
      try {
        // The hidden input named action shadows form.action in the browser DOM.
        const response = await fetch(form.getAttribute('action'), {
          method: 'POST', credentials: 'same-origin', redirect: 'error',
          headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'X-Insteon-Fragment': 'device' }, body
        });
        if (response.status === 401) { authenticate(); message(card, 'Authentication is required. Reload this page to sign in.', true); return; }
        const replacement = await parseCard(response, card.id);
        if (naming && response.ok) { form.reset(); form.closest('details').open = false; }
        install(card, replacement, focus);
      } catch {
        message(card, naming ? 'Could not confirm the name was saved. Refresh the page to check.' : 'Could not update this card. The command may have reached the device. Read status before repeating a control.', true);
      } finally {
        if (card.isConnected) {
          delete card.dataset.pending;
          card.removeAttribute('aria-busy');
          buttons.forEach(([button, disabled]) => { button.disabled = disabled; });
        }
        drain();
      }
    });
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') { connect(); synchronize(); } });
    window.addEventListener('pagehide', () => {
      active = false;
      generation++;
      connected = false;
      live.stop();
      clearTimeout(retryTimer);
      retryTimer = 0;
      cacheController?.abort();
      clearTimeout(cacheTimeout);
      listNeeded = true;
    });
    window.addEventListener('pageshow', event => { active = true; connect(); if (event.persisted) synchronize(); });
    connect();
  })();
  """#
}
