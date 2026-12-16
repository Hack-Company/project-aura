# Aura per Apple Watch

App watchOS (SwiftUI) collegata all'app dell'iPhone con WatchConnectivity:
tocco = parla con Aura, ultima frase di Aura sul polso, vibrazione leggera
per gli avvisi e forte per quelli urgenti.

- Generare il progetto: `brew install xcodegen && xcodegen` in questa cartella.
- La CI la compila per il simulatore senza firma (workflow iOS).
- Per installarla su un orologio vero serve firmarla insieme all'app iPhone
  (Xcode con Apple ID, oppure account Apple Developer 99 €/anno).
