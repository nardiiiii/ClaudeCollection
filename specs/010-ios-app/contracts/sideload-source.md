# Contratto: sorgente per il sideload

**Indirizzo**: `https://github.com/nardiiiii/ClaudeCollection/releases/download/ios/source.json`. Non cambia mai.

La release `ios` è una *pre-release*. Contiene `source.json`, l'icona e un file per versione: `ClaudeCollection-<versione>.ipa`.

```json
{
  "name": "ClaudeCollection",
  "apps": [{
    "name": "ClaudeCollection",
    "bundleIdentifier": "local.claudeprojects.ios",
    "developerName": "…",
    "localizedDescription": "…",
    "iconURL": "https://…/releases/download/ios/icon.png",
    "versions": [{
      "version": "1.0.0", "buildVersion": "1", "date": "2027-01-31",
      "localizedDescription": "…", "downloadURL": "https://…/ClaudeCollection-1.0.0.ipa",
      "size": 1234567, "minOSVersion": "26.0"
    }],
    "appPermissions": { "entitlements": [], "privacy": { "NSCameraUsageDescription": "…" } }
  }]
}
```

## Regole

- `scripts/make_ios_source.py` lo genera dall'`.ipa`: versione, build, dimensione, versione minima, autorizzazioni e testi dei permessi vengono da lì. AltStore rifiuta l'app se non corrispondono.
- Le versioni vanno dalla più nuova alla più vecchia, al massimo 10.
- `bundleIdentifier` non cambia mai: cambiarlo farebbe perdere il collegamento.
- Si carica prima l'`.ipa` e per ultimo `source.json`, che non deve nominare file mancanti.
- Una versione già presente non si ripubblica. Per pubblicare si alza `MARKETING_VERSION` nel progetto iOS.
- L'`.ipa` non è firmato e non contiene dati dell'utente (FR-033).
- Un errore della compilazione iOS non blocca il DMG, e viceversa.
