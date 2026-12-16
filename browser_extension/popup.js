const out = document.getElementById('out');
async function ask(q) {
  out.className = 'busy';
  out.textContent = 'Aura sta leggendo…';
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    const page = tab ? await auraPage(tab.id) : {};
    out.textContent = await auraAsk(q, page);
    out.className = '';
  } catch (e) {
    out.className = 'err';
    out.textContent = e.message;
  }
}
document.getElementById('f').addEventListener('submit', (e) => {
  e.preventDefault();
  const q = document.getElementById('q').value.trim();
  if (q) ask(q);
});
for (const b of document.querySelectorAll('.quick button')) {
  b.addEventListener('click', () => ask(b.dataset.q));
}
