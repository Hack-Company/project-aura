if (typeof importScripts === 'function') importScripts('aura.js');

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.create({ id: 'sum', title: 'Riassumi la pagina con Aura', contexts: ['page'] });
  chrome.contextMenus.create({ id: 'sel', title: 'Chiedi ad Aura: "%s"', contexts: ['selection'] });
  chrome.storage.local.get('code').then(({ code }) => {
    if (!code) chrome.runtime.openOptionsPage();
  });
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  const q = info.menuItemId === 'sum'
    ? 'Riassumi questa pagina in pochi punti.'
    : 'Spiegami questo testo: ' + info.selectionText;
  let text;
  try {
    text = await auraAsk(q, await auraPage(tab.id));
  } catch (e) {
    text = e.message;
  }
  // The answer appears on the page in a small card.
  await chrome.scripting.executeScript({
    target: { tabId: tab.id },
    args: [text],
    func: (t) => {
      const old = document.getElementById('aura-card');
      if (old) old.remove();
      const d = document.createElement('div');
      d.id = 'aura-card';
      d.style.cssText = 'position:fixed;right:20px;bottom:20px;max-width:420px;max-height:60vh;overflow:auto;z-index:2147483647;' +
        'background:#0d1220;color:#eef;border:1px solid #5aa9ff55;border-radius:14px;padding:14px 16px;font:14px/1.45 system-ui;' +
        'box-shadow:0 12px 40px #0008;white-space:pre-wrap';
      d.textContent = t;
      d.title = 'Clic per chiudere';
      d.onclick = () => d.remove();
      document.body.appendChild(d);
    },
  }).catch(() => {});
});
