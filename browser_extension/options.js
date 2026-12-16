const st = document.getElementById('st');
const input = document.getElementById('code');
auraCode().then((c) => { input.value = c; });
document.getElementById('f').addEventListener('submit', async (e) => {
  e.preventDefault();
  await chrome.storage.local.set({ code: input.value.trim() });
  st.textContent = 'Provo…';
  try {
    const r = await fetch(AURA + '/ping', { headers: { 'x-aura-token': input.value.trim() } });
    st.textContent = r.ok ? 'Collegata ad Aura.' : 'Codice non valido.';
  } catch (_) {
    st.textContent = 'Aura non risponde: è aperta su questo PC?';
  }
});
