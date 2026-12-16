// Shared by popup and background: talks to Aura on this PC only.
const AURA = 'http://127.0.0.1:47703';

async function auraCode() {
  const { code } = await chrome.storage.local.get('code');
  return code || '';
}

async function auraAsk(q, page) {
  const code = await auraCode();
  if (!code) throw new Error('Incolla il codice di Aura nelle opzioni dell\'estensione.');
  let res;
  try {
    res = await fetch(AURA + '/ask', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-aura-token': code },
      body: JSON.stringify({ q, ...page }),
    });
  } catch (_) {
    throw new Error('Aura non risponde: è aperta su questo PC?');
  }
  const j = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(j.error || 'Errore ' + res.status);
  return j.answer || '';
}

// Title, address, selection and the readable text of the current tab.
async function auraPage(tabId) {
  try {
    const [r] = await chrome.scripting.executeScript({
      target: { tabId },
      func: () => ({
        title: document.title,
        url: location.href,
        selection: String(getSelection() || '').slice(0, 4000),
        text: (document.querySelector('article, main') || document.body).innerText.slice(0, 12000),
      }),
    });
    return r.result;
  } catch (_) {
    return {}; // browser pages (settings, store) can't be read
  }
}
