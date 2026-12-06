const { t } = spotcat.i18n;
const $ = (id) => document.getElementById(id);

const SOURCE_LANGS = ['auto', 'zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es'];
const TARGET_LANGS = ['zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es'];

const LANG_NAME_FOR_AI = {
  'zh-CN': 'Simplified Chinese',
  'zh-TW': 'Traditional Chinese',
  'en': 'English',
  'ja': 'Japanese',
  'ko': 'Korean',
  'fr': 'French',
  'de': 'German',
  'es': 'Spanish',
};

const sourceEl = $('source');
const resultEl = $('result');
const placeholderEl = $('result-placeholder');
const errorBoxEl = $('error-box');
const errorTextEl = $('error-text');
const errorActionEl = $('error-action');
const statusEl = $('status');
const copyBtn = $('copy');
const clearBtn = $('clear');
const detectedBadgeEl = $('detected-badge');
const effectiveTargetEl = $('effective-target');
const sourceBtn = $('source-btn');
const targetBtn = $('target-btn');
const sourceMenu = $('source-menu');
const targetMenu = $('target-menu');

let sourceLang = 'auto';
let targetLang = 'zh-CN';
let engine = 'google';
let lastOutput = '';
let lastDetected = null;
let requestToken = 0;
let debounceTimer = null;
let activeAbort = null;
let toastTimer = null;

function langLabel(code) {
  return t(`lang.${code}`);
}

function normalizeLang(code) {
  if (!code) return null;
  const lower = String(code).toLowerCase();
  if (lower === 'zh-tw' || lower === 'zh-hant' || lower === 'zh-hk') return 'zh-TW';
  if (lower.startsWith('zh')) return 'zh-CN';
  if (lower.startsWith('en')) return 'en';
  if (lower.startsWith('ja')) return 'ja';
  if (lower.startsWith('ko')) return 'ko';
  if (lower.startsWith('fr')) return 'fr';
  if (lower.startsWith('de')) return 'de';
  if (lower.startsWith('es')) return 'es';
  return null;
}

function resolveTarget(detected) {
  if (sourceLang !== 'auto') {
    return targetLang;
  }
  if (detected && detected === targetLang) {
    return targetLang === 'zh-CN' ? 'en' : 'zh-CN';
  }
  return targetLang;
}

function renderMenus() {
  $('source-label').textContent = langLabel(sourceLang);
  $('target-label').textContent = langLabel(targetLang);

  sourceMenu.replaceChildren(
    ...SOURCE_LANGS.map((code) => {
      const li = document.createElement('li');
      li.className = 'lang-option' + (code === sourceLang ? ' active' : '');
      li.setAttribute('role', 'option');
      li.setAttribute('aria-selected', String(code === sourceLang));
      const text = document.createElement('span');
      text.textContent = langLabel(code);
      li.append(text);
      if (code === sourceLang) {
        const check = document.createElement('span');
        check.className = 'check';
        check.textContent = '✓';
        li.append(check);
      }
      li.addEventListener('click', (e) => {
        e.stopPropagation();
        sourceLang = code;
        closeMenus();
        renderMenus();
        savePrefs();
        runTranslate(true);
      });
      return li;
    })
  );

  targetMenu.replaceChildren(
    ...TARGET_LANGS.map((code) => {
      const li = document.createElement('li');
      li.className = 'lang-option' + (code === targetLang ? ' active' : '');
      li.setAttribute('role', 'option');
      li.setAttribute('aria-selected', String(code === targetLang));
      const text = document.createElement('span');
      text.textContent = langLabel(code);
      li.append(text);
      if (code === targetLang) {
        const check = document.createElement('span');
        check.className = 'check';
        check.textContent = '✓';
        li.append(check);
      }
      li.addEventListener('click', (e) => {
        e.stopPropagation();
        targetLang = code;
        closeMenus();
        renderMenus();
        savePrefs();
        runTranslate(true);
      });
      return li;
    })
  );
}

function toggleMenu(which) {
  const isSource = which === 'source';
  const menu = isSource ? sourceMenu : targetMenu;
  const btn = isSource ? sourceBtn : targetBtn;
  const opening = menu.hidden;
  closeMenus();
  if (opening) {
    menu.hidden = false;
    btn.setAttribute('aria-expanded', 'true');
  }
}

function closeMenus() {
  sourceMenu.hidden = true;
  targetMenu.hidden = true;
  sourceBtn.setAttribute('aria-expanded', 'false');
  targetBtn.setAttribute('aria-expanded', 'false');
}

function renderEngine() {
  $('engine-google').setAttribute('aria-pressed', String(engine === 'google'));
  $('engine-ai').setAttribute('aria-pressed', String(engine === 'ai'));
}

function savePrefs() {
  spotcat.storage.set('sourceLang', sourceLang);
  spotcat.storage.set('targetLang', targetLang);
  spotcat.storage.set('engine', engine);
}

function setOutput(text) {
  lastOutput = text;
  resultEl.textContent = text;
  placeholderEl.hidden = Boolean(text);
  copyBtn.disabled = !text;
}

function clearError() {
  errorBoxEl.hidden = true;
  errorActionEl.hidden = true;
  errorActionEl.onclick = null;
}

function showError(message, actionLabel, onAction) {
  errorTextEl.textContent = message;
  errorBoxEl.hidden = false;
  if (actionLabel && onAction) {
    errorActionEl.textContent = actionLabel;
    errorActionEl.hidden = false;
    errorActionEl.onclick = onAction;
  } else {
    errorActionEl.hidden = true;
  }
}

function updateBadges(detected, effectiveTarget) {
  if (sourceLang === 'auto' && detected) {
    detectedBadgeEl.textContent = `${t('detectedPrefix')} ${langLabel(detected)}`;
    detectedBadgeEl.hidden = false;
  } else {
    detectedBadgeEl.hidden = true;
  }

  if (effectiveTarget && effectiveTarget !== targetLang) {
    effectiveTargetEl.textContent = `→ ${langLabel(effectiveTarget)}`;
    effectiveTargetEl.hidden = false;
  } else {
    effectiveTargetEl.hidden = true;
  }
}

function toast(msg) {
  $('toast').textContent = msg;
  $('toast').classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => $('toast').classList.remove('show'), 1800);
}

function cancelOngoing() {
  if (activeAbort) {
    activeAbort.abort();
    activeAbort = null;
  }
}

async function translateGoogle(text, sl, tl) {
  const url =
    'https://translate.googleapis.com/translate_a/single?client=gtx&dt=t' +
    `&sl=${encodeURIComponent(sl)}` +
    `&tl=${encodeURIComponent(tl)}` +
    `&q=${encodeURIComponent(text)}`;
  const res = await spotcat.fetch(url, { timeout: 10000 });
  if (!res || res.status !== 200 || !res.body) {
    throw new Error(`HTTP ${res?.status ?? 0}`);
  }
  const data = JSON.parse(res.body);
  const translated = Array.isArray(data?.[0])
    ? data[0].map((seg) => (Array.isArray(seg) ? seg[0] || '' : '')).join('')
    : '';
  const detected = normalizeLang(data?.[2]);
  return { translated, detected };
}

async function translateAI(text, sl, tl, token, signal) {
  const info = await spotcat.ai.info();
  if (token !== requestToken) return;
  if (!info?.configured) {
    setOutput('');
    statusEl.textContent = '';
    showError(t('aiNotConfigured'), t('openModelSettings'), () => {
      spotcat.openSettings('models');
    });
    return;
  }

  const targetName = LANG_NAME_FOR_AI[tl] || tl;
  const sourceHint = sl === 'auto' ? 'the detected source language' : (LANG_NAME_FOR_AI[sl] || sl);
  const systemPrompt =
    `You are a precise translator. Translate the user's text from ${sourceHint} into ${targetName}. ` +
    `Output ONLY the translated text without explanations, quotes, or extra commentary, preserving original line breaks.`;

  let accumulated = '';
  const finalText = await spotcat.ai.chat({
    messages: [
      { role: 'system', content: systemPrompt },
      { role: 'user', content: text },
    ],
    signal,
    onDelta(delta) {
      if (token !== requestToken) return;
      accumulated += delta;
      setOutput(accumulated);
    },
  });
  if (token !== requestToken) return;
  if (typeof finalText === 'string' && finalText) {
    setOutput(finalText);
  }
}

async function runTranslate(immediate = false) {
  clearTimeout(debounceTimer);
  const text = sourceEl.value;
  clearBtn.hidden = !text;

  if (!text.trim()) {
    requestToken += 1;
    cancelOngoing();
    lastDetected = null;
    setOutput('');
    clearError();
    statusEl.textContent = '';
    updateBadges(null, null);
    return;
  }

  const delay = immediate ? 0 : engine === 'google' ? 220 : 420;
  debounceTimer = setTimeout(async () => {
    const token = ++requestToken;
    cancelOngoing();
    clearError();
    statusEl.textContent = t('translating');

    let detected = null;
    try {
      const rawDetected = await spotcat.detectLanguage(text);
      if (token !== requestToken) return;
      detected = normalizeLang(rawDetected);
    } catch (_) {
      detected = null;
    }
    lastDetected = detected;
    const effectiveTarget = resolveTarget(detected);
    updateBadges(detected, effectiveTarget);

    const sl = sourceLang === 'auto' ? 'auto' : sourceLang;
    if (engine === 'google') {
      try {
        const res = await translateGoogle(text, sl, effectiveTarget);
        if (token !== requestToken) return;
        const gDetected = res.detected || detected;
        if (gDetected) {
          lastDetected = gDetected;
          const nextTarget = resolveTarget(gDetected);
          if (nextTarget !== effectiveTarget) {
            const retry = await translateGoogle(text, sl, nextTarget);
            if (token !== requestToken) return;
            updateBadges(gDetected, nextTarget);
            setOutput(retry.translated);
            statusEl.textContent = '';
            return;
          }
          updateBadges(gDetected, effectiveTarget);
        }
        setOutput(res.translated);
        statusEl.textContent = '';
      } catch (_) {
        if (token !== requestToken) return;
        statusEl.textContent = '';
        showError(t('googleError'), t('switchToAI'), () => {
          setEngine('ai');
        });
      }
      return;
    }

    const controller = new AbortController();
    activeAbort = controller;
    try {
      await translateAI(text, sl, effectiveTarget, token, controller.signal);
      if (token === requestToken) statusEl.textContent = '';
    } catch (err) {
      if (token !== requestToken || err?.name === 'AbortError' || err?.message === 'Cancelled') return;
      statusEl.textContent = '';
      showError(t('aiError', { msg: err?.message || 'Error' }));
    } finally {
      if (activeAbort === controller) activeAbort = null;
    }
  }, delay);
}

function setEngine(next) {
  if (engine === next) return;
  engine = next;
  renderEngine();
  savePrefs();
  runTranslate(true);
}

function swapLanguages() {
  const currentSource = sourceLang === 'auto' ? (lastDetected || (targetLang === 'zh-CN' ? 'en' : 'zh-CN')) : sourceLang;
  const currentTarget = resolveTarget(lastDetected);
  sourceLang = currentTarget;
  targetLang = currentSource;
  lastDetected = null;
  renderMenus();
  savePrefs();
  if (lastOutput.trim()) {
    sourceEl.value = lastOutput;
  }
  runTranslate(true);
  sourceEl.focus();
}

async function copyResult() {
  if (!lastOutput) return;
  try {
    await spotcat.copyText(lastOutput);
    toast(t('copied'));
  } catch (_) {
    toast(t('copyError'));
  }
}

function stripCommandPrefix(raw) {
  const text = (raw || '').trim();
  const lower = text.toLowerCase();
  for (const prefix of ['translate', 'fanyi', '翻译', 'tr', 'fy']) {
    if (lower === prefix) return '';
    if (lower.startsWith(prefix + ' ')) {
      return text.slice(prefix.length).trim();
    }
  }
  return text;
}

sourceBtn.addEventListener('click', (e) => {
  e.stopPropagation();
  toggleMenu('source');
});

targetBtn.addEventListener('click', (e) => {
  e.stopPropagation();
  toggleMenu('target');
});

document.addEventListener('click', () => closeMenus());

$('swap').addEventListener('click', swapLanguages);
$('clear').addEventListener('click', () => {
  sourceEl.value = '';
  runTranslate(true);
  sourceEl.focus();
});

$('engine-google').addEventListener('click', () => setEngine('google'));
$('engine-ai').addEventListener('click', () => setEngine('ai'));
copyBtn.addEventListener('click', copyResult);

sourceEl.addEventListener('input', () => runTranslate(false));

document.addEventListener('keydown', (e) => {
  if (e.isComposing) return;
  if (e.metaKey && e.key === 'Enter') {
    e.preventDefault();
    if (e.shiftKey && lastOutput) {
      spotcat.paste(lastOutput);
    } else {
      copyResult();
    }
    return;
  }
  if (e.metaKey && e.shiftKey && e.key.toLowerCase() === 's') {
    e.preventDefault();
    swapLanguages();
  }
});

spotcat.onEnter(async (enter) => {
  try {
    const [savedSource, savedTarget, savedEngine] = await Promise.all([
      spotcat.storage.get('sourceLang'),
      spotcat.storage.get('targetLang'),
      spotcat.storage.get('engine'),
    ]);
    if (savedSource && SOURCE_LANGS.includes(savedSource)) sourceLang = savedSource;
    if (savedTarget && TARGET_LANGS.includes(savedTarget)) targetLang = savedTarget;
    if (savedEngine === 'google' || savedEngine === 'ai') engine = savedEngine;
  } catch (_) {}

  renderMenus();
  renderEngine();

  const initial = stripCommandPrefix(enter?.payload || '');
  sourceEl.value = initial;
  if (initial) {
    runTranslate(true);
  } else {
    runTranslate(true);
  }
  sourceEl.focus();
});
