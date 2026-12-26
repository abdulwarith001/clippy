// Theme toggle (follows system by default)
const root = document.documentElement;
const savedTheme = localStorage.getItem('clippy-theme');
if (savedTheme === 'light' || savedTheme === 'dark') {
  root.dataset.theme = savedTheme;
}

document.getElementById('theme-toggle')?.addEventListener('click', () => {
  const isDark = root.dataset.theme
    ? root.dataset.theme === 'dark'
    : window.matchMedia('(prefers-color-scheme: dark)').matches;
  const next = isDark ? 'light' : 'dark';
  root.dataset.theme = next;
  localStorage.setItem('clippy-theme', next);
});

// Generic copy buttons (hero agent prompt + setup command)
function flashButtonText(btn, label = 'Copied!') {
  const span = btn.querySelector('span') || btn;
  const original = span.textContent;
  span.textContent = label;
  setTimeout(() => { span.textContent = original; }, 1600);
}

document.querySelectorAll('[data-copy]').forEach((btn) => {
  btn.addEventListener('click', async () => {
    const text = btn.getAttribute('data-copy');
    if (!text) return;
    try {
      await navigator.clipboard.writeText(text);
      flashButtonText(btn, 'Copied!');
    } catch {
      flashButtonText(btn, 'Copy failed');
    }
  });
});

// Interactive Dual-Device Clipboard Playground
let clips = [
  { id: 1, kind: 'text', text: 'Face ID lock screen matches MacPeek', time: '2m', pinned: true, source: 'Mac' },
  { id: 2, kind: 'url', text: 'localhost:5173', full: 'http://localhost:5173/', time: '9m', pinned: false, source: 'Mac' },
  { id: 3, kind: 'image', text: 'Image', size: '741 KB', time: '14m', pinned: false, source: 'Mac' },
  { id: 4, kind: 'text', text: 'Meeting moved to 4:30 PM', time: '28m', pinned: false, source: 'iPhone' },
];
let nextId = 5;
let activeFilter = 'all';
let layoutMode = 'compact'; // compact | cards
let searchQuery = '';
let isSelecting = false;
const selectedIds = new Set();

const iosList = document.getElementById('ios-list');
const filterBtn = document.getElementById('ios-filter-btn');
const filterLabel = document.getElementById('ios-filter-label');
const filterMenu = document.getElementById('ios-filter-menu');
const layoutBtn = document.getElementById('ios-layout-btn');
const selectBtn = document.getElementById('ios-select-btn');
const headerNormal = document.getElementById('ios-header-normal');
const headerSelect = document.getElementById('ios-header-select');
const selectCount = document.getElementById('ios-select-count');
const selectAllBtn = document.getElementById('ios-select-all');
const cancelSelectBtn = document.getElementById('ios-cancel-select');
const dockSearch = document.getElementById('ios-dock-search');
const dockDelete = document.getElementById('ios-dock-delete');
const deleteBtn = document.getElementById('ios-delete-btn');
const searchInput = document.getElementById('ios-search-input');
const pasteBtn = document.getElementById('ios-paste-btn');
const toastEl = document.getElementById('ios-toast');
const wirePulse = document.getElementById('wire-pulse');

let toastTimer = null;
function showToast(msg) {
  if (!toastEl) return;
  toastEl.textContent = msg;
  toastEl.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { toastEl.hidden = true; }, 1400);
}

function pulseSyncWire() {
  if (!wirePulse) return;
  wirePulse.classList.remove('is-firing');
  void wirePulse.offsetWidth;
  wirePulse.classList.add('is-firing');
}

function visibleClips() {
  const q = searchQuery.trim().toLowerCase();
  return clips.filter((c) => {
    if (activeFilter !== 'all' && c.kind !== activeFilter) return false;
    if (!q) return true;
    return c.text.toLowerCase().includes(q) || (c.full || '').toLowerCase().includes(q) || c.source.toLowerCase().includes(q);
  });
}

function updateFilterCounts() {
  const counts = {
    all: clips.length,
    text: clips.filter((c) => c.kind === 'text').length,
    url: clips.filter((c) => c.kind === 'url').length,
    image: clips.filter((c) => c.kind === 'image').length,
  };
  const labels = { all: 'All', text: 'Text', url: 'Links', image: 'Images' };
  filterMenu?.querySelectorAll('button[data-filter]').forEach((btn) => {
    const f = btn.dataset.filter;
    btn.textContent = `${labels[f]} (${counts[f]})`;
    btn.classList.toggle('is-active', f === activeFilter);
  });
  if (filterLabel) filterLabel.textContent = labels[activeFilter];
}

function formatURL(raw) {
  try {
    const u = new URL(raw);
    const host = u.host.replace(/^www\./, '');
    return u.pathname && u.pathname !== '/' ? `${host}${u.pathname}` : host;
  } catch {
    return raw;
  }
}

function addDemoClip({ kind, text, full = null, size = null, source = 'Mac' }) {
  const match = clips.find((c) => c.kind === kind && c.text === text && c.full === full);
  if (match) {
    match.time = 'now';
    clips = [match, ...clips.filter((c) => c.id !== match.id)];
  } else {
    clips.unshift({ id: nextId++, kind, text, full, size, time: 'now', pinned: false, source });
  }
  pulseSyncWire();
  showToast('Synced to iPhone');
  renderList();
}

function renderList() {
  if (!iosList) return;
  updateFilterCounts();

  const items = visibleClips();
  const pinned = items.filter((c) => c.pinned);
  const today = items.filter((c) => !c.pinned);

  headerNormal.hidden = isSelecting;
  headerSelect.hidden = !isSelecting;
  dockSearch.hidden = isSelecting;
  dockDelete.hidden = !isSelecting;

  if (isSelecting) {
    selectCount.textContent = selectedIds.size ? `${selectedIds.size} Selected` : 'Select Clips';
    const allVisSel = items.length > 0 && items.every((i) => selectedIds.has(i.id));
    selectAllBtn.textContent = allVisSel ? 'Deselect All' : 'Select All';
    deleteBtn.disabled = selectedIds.size === 0;
    deleteBtn.textContent = selectedIds.size ? `Delete (${selectedIds.size})` : 'Delete';
  }

  iosList.textContent = '';

  const renderGroup = (title, groupItems) => {
    if (!groupItems.length) return;
    const sec = document.createElement('div');
    sec.className = 'ios-sec-label';
    sec.innerHTML = `<span>${title}</span><span>${groupItems.length}</span>`;
    iosList.appendChild(sec);

    groupItems.forEach((item) => {
      const row = document.createElement('div');
      row.className = `ios-row ${layoutMode === 'cards' ? 'is-card' : ''} ${selectedIds.has(item.id) ? 'is-selected' : ''}`;

      const checkHTML = isSelecting
        ? `<span class="ios-check ${selectedIds.has(item.id) ? 'is-on' : ''}">${selectedIds.has(item.id) ? '✓' : ''}</span>`
        : '';

      if (layoutMode === 'cards') {
        const bodyHTML = item.kind === 'image'
          ? `<div class="ios-card-photo"></div><div class="ios-row-sub">${item.size || '741 KB'}</div>`
          : item.kind === 'url'
            ? `<div class="ios-row-main is-url"><span>↗</span><span class="ios-row-text">${escapeHTML(item.text)}</span></div>`
            : `<div class="ios-row-main"><div class="ios-row-text">${escapeHTML(item.text)}</div></div>`;

        row.innerHTML = `
          <div class="ios-card-meta">
            <span style="display:inline-flex;align-items:center;gap:6px;">${checkHTML}${item.source} · ${item.time}</span>
            <span class="ios-row-actions">
              <button type="button" class="ios-mini-btn ${item.pinned ? 'is-pinned' : ''}" data-act="pin" title="Pin">${item.pinned ? '●' : '○'}</button>
              <button type="button" class="ios-mini-btn is-del" data-act="del" title="Delete">✕</button>
            </span>
          </div>
          ${bodyHTML}
        `;
      } else {
        const thumbHTML = item.kind === 'image' ? '<span class="fake-photo" style="width:32px;height:32px;border-radius:7px;"></span>' : '';
        const textHTML = item.kind === 'image'
          ? `<div class="ios-row-main"><div>Image</div><div class="ios-row-sub">${item.size || '741 KB'}</div></div>`
          : item.kind === 'url'
            ? `<div class="ios-row-main is-url"><span>↗</span><span class="ios-row-text">${escapeHTML(item.text)}</span></div>`
            : `<div class="ios-row-main"><div class="ios-row-text">${escapeHTML(item.text)}</div></div>`;

        row.innerHTML = `
          ${checkHTML}
          ${thumbHTML}
          ${textHTML}
          <span class="ios-row-actions">
            <button type="button" class="ios-mini-btn ${item.pinned ? 'is-pinned' : ''}" data-act="pin" title="Pin">${item.pinned ? '★' : '☆'}</button>
            <span class="ios-row-time">${item.time}</span>
          </span>
        `;
      }

      row.addEventListener('click', (e) => {
        const actBtn = e.target.closest('[data-act]');
        if (actBtn) {
          e.stopPropagation();
          if (actBtn.dataset.act === 'pin') {
            item.pinned = !item.pinned;
            renderList();
          } else if (actBtn.dataset.act === 'del') {
            clips = clips.filter((c) => c.id !== item.id);
            selectedIds.delete(item.id);
            renderList();
            showToast('Deleted');
          }
          return;
        }
        if (isSelecting) {
          if (selectedIds.has(item.id)) selectedIds.delete(item.id);
          else selectedIds.add(item.id);
          renderList();
        } else {
          showToast('✓ Copied');
        }
      });

      iosList.appendChild(row);
    });
  };

  if (!items.length) {
    const empty = document.createElement('p');
    empty.style.cssText = 'text-align:center;color:var(--tertiary);font-size:0.76rem;padding:2.5rem 0;';
    empty.textContent = 'No matching clips';
    iosList.appendChild(empty);
  } else {
    renderGroup('Pinned', pinned);
    renderGroup('Today', today);
  }
}

function escapeHTML(str) {
  return String(str).replace(/[&<>"']/g, (m) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));
}

// Mac demo source slips
document.querySelectorAll('.source-slip').forEach((btn) => {
  btn.addEventListener('click', () => {
    btn.classList.add('is-flashing');
    setTimeout(() => btn.classList.remove('is-flashing'), 550);
    const kind = btn.dataset.demoCopy;
    if (kind === 'image') {
      addDemoClip({ kind: 'image', text: btn.dataset.label || 'Image', size: btn.dataset.size || '741 KB' });
    } else if (kind === 'url') {
      const full = btn.dataset.content;
      addDemoClip({ kind: 'url', text: formatURL(full), full });
    } else {
      addDemoClip({ kind: 'text', text: btn.dataset.content });
    }
  });
});

document.getElementById('custom-copy-form')?.addEventListener('submit', (e) => {
  e.preventDefault();
  const input = document.getElementById('custom-copy-input');
  const val = input.value.trim();
  if (!val) return;
  const isUrl = /^https?:\/\/\S+$/i.test(val);
  addDemoClip(isUrl ? { kind: 'url', text: formatURL(val), full: val } : { kind: 'text', text: val });
  input.value = '';
});

// Dropdown filter
filterBtn?.addEventListener('click', (e) => {
  e.stopPropagation();
  const open = !filterMenu.hidden;
  filterMenu.hidden = open;
  filterBtn.setAttribute('aria-expanded', String(!open));
});
filterMenu?.addEventListener('click', (e) => {
  const btn = e.target.closest('button[data-filter]');
  if (!btn) return;
  activeFilter = btn.dataset.filter;
  filterMenu.hidden = true;
  filterBtn.setAttribute('aria-expanded', 'false');
  renderList();
});
document.addEventListener('click', () => {
  if (filterMenu) {
    filterMenu.hidden = true;
    filterBtn?.setAttribute('aria-expanded', 'false');
  }
});

layoutBtn?.addEventListener('click', () => {
  layoutMode = layoutMode === 'compact' ? 'cards' : 'compact';
  renderList();
});

selectBtn?.addEventListener('click', () => {
  isSelecting = true;
  selectedIds.clear();
  renderList();
});

cancelSelectBtn?.addEventListener('click', () => {
  isSelecting = false;
  selectedIds.clear();
  renderList();
});

selectAllBtn?.addEventListener('click', () => {
  const vis = visibleClips();
  const allSel = vis.length > 0 && vis.every((i) => selectedIds.has(i.id));
  vis.forEach((i) => (allSel ? selectedIds.delete(i.id) : selectedIds.add(i.id)));
  renderList();
});

deleteBtn?.addEventListener('click', () => {
  const count = selectedIds.size;
  if (!count) return;
  clips = clips.filter((c) => !selectedIds.has(c.id));
  selectedIds.clear();
  isSelecting = false;
  renderList();
  showToast(`Deleted ${count}`);
});

searchInput?.addEventListener('input', (e) => {
  searchQuery = e.target.value;
  renderList();
});

pasteBtn?.addEventListener('click', async () => {
  try {
    const txt = await navigator.clipboard.readText();
    if (txt.trim()) {
      const isUrl = /^https?:\/\/\S+$/i.test(txt.trim());
      addDemoClip(isUrl ? { kind: 'url', text: formatURL(txt.trim()), full: txt.trim(), source: 'iPhone' } : { kind: 'text', text: txt.trim(), source: 'iPhone' });
      return;
    }
  } catch {
    // Browser denied clipboard read — fall back gracefully to demo slip
  }
  addDemoClip({ kind: 'text', text: 'Saved via Back Tap shortcut', source: 'iPhone' });
});

renderList();

// 7-Day Retention Scrubber
const scrubber = document.getElementById('day-scrubber');
const scrubLabel = document.getElementById('scrub-day-label');
const rSlips = Array.from(document.querySelectorAll('.r-slip'));

function updateRetention() {
  if (!scrubber) return;
  const elapsed = Number(scrubber.value);
  if (scrubLabel) {
    scrubLabel.textContent = elapsed === 0 ? 'Day 0 (Now)' : `Day +${elapsed}`;
  }
  rSlips.forEach((slip) => {
    const isPinned = slip.dataset.pinned === 'true';
    const baseRemaining = Number(slip.dataset.age);
    const status = slip.querySelector('.r-status');
    if (isPinned) {
      slip.classList.remove('is-expired');
      if (status) status.textContent = 'Pinned — kept safe';
      return;
    }
    const left = baseRemaining - elapsed;
    if (left < 0) {
      slip.classList.add('is-expired');
      if (status) status.textContent = 'Auto-expired & deleted from disk';
    } else {
      slip.classList.remove('is-expired');
      if (status) status.textContent = left === 0 ? 'Expires today' : `Expires in ${left}d`;
    }
  });
}

scrubber?.addEventListener('input', updateRetention);
updateRetention();

// Setup Tabs
const setupTabs = document.querySelectorAll('.setup-tabs button');
const setupPanels = document.querySelectorAll('.setup-panel');
setupTabs.forEach((tab) => {
  tab.addEventListener('click', () => {
    const target = tab.dataset.tab;
    setupTabs.forEach((t) => t.setAttribute('aria-selected', String(t === tab)));
    setupPanels.forEach((p) => { p.hidden = p.dataset.panel !== target; });
  });
});
