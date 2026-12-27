// The texts of MatPaper in the App Store, as they stand in App Store Connect (docs/RELEASE.md › The App Store). `node store/texts.mjs` checks them against Apple's
// limits. A change is made here first. Nothing in here promises what the app does not do; the account for App Review is on the demo server only, never in here.
export const common = {
  bundle: 'info.schmoldt.matpaper', copyright: '2026 Matthias Schmoldt', categories: ['PRODUCTIVITY', 'BUSINESS'], colors: ['#3da552', '#268538', '#0f4a1e'],
  urls: { support: 'https://matthix.de/app-support#matpaper', privacy: 'https://matthix.de/datenschutz#matpaper-app' },
  reviewNotes: `MatPaper is the app of MatPaper, a document archive that people run on a server of their own (github.com/Real-TTX/MatPaper). For this review there is a demo server with invented letters:

1. Tap "Connect server" (German: "Server verbinden").
2. Enter the address demo-matpaper.schmoldt.it and tap "Connect".
3. The app shows a code and opens the page of the server. Sign in there with the user name and the password given above, check that the code is the same and tap "Allow" ("Erlauben").
4. Close the page. The app goes on by itself and shows the documents.

What to try: "Inbox" has three letters that wait to be checked. "Scan" opens the camera, finds a sheet of paper, takes the page by itself and sends it into the inbox. "Documents" has the search and the filters.

The demo server is ours, holds invented data only and cannot be reached from there to anything else. The camera is used only to scan documents and to read the archive number on a paper; a scan goes to the connected server or NAS and nowhere else. The local network is used only when somebody connects a server or a NAS at home.

ABOUT THE APP (the questions of guideline 2.1)

Purpose and audience: for people, families and small companies who keep their letters and invoices in an archive of their own instead of in folders or in a cloud. The app scans a letter, helps to file it and finds it again.

Account: none can be made in the app. An account on a MatPaper server is given by the person who runs that server.

External services: none of ours. The app talks only to the MatPaper server or the NAS the person connects. The sheet of paper is found on the device (Apple Vision), the text is recognised by that server. A person who runs a server may connect an AI service of their own there that suggests a correspondent; the demo server has none. No payment, no advertising, no analytics.

Regions: the same functions in all countries; English and German.

Regulated industry, protected material: none.

In-app purchases: none. The app is free.`,
};

export const texts = {
  de: {
    name: 'MatPaper',
    subtitle: 'Briefe scannen und finden',
    promotional: 'Rechnung, Vertrag, Bescheid: mit dem iPhone scannen, im Eingang prüfen und später in Sekunden finden. Auf deinem eigenen Server oder NAS.',
    keywords: 'Dokumente,Scanner,Archiv,Rechnung,Vertrag,Ablage,PDF,Texterkennung,papierlos,NAS,Belege,DMS,Büro',
    description: `MatPaper ist die App zu deinem eigenen Dokumentenarchiv: Briefe scannen, prüfen, ablegen und wiederfinden.

DAS BRAUCHST DU
MatPaper ist kein Cloud-Dienst. Die App verbindet sich mit einem MatPaper-Server, den du selbst betreibst, oder mit einer Bibliothek von MatPaper Desktop auf deinem NAS. Mehr dazu steht auf github.com/Real-TTX/MatPaper.

SCANNEN
• Die Kamera findet das Blatt, stellt es gerade und löst von selbst aus
• Mehrere Seiten werden ein PDF. Jede Seite lässt sich zuschneiden, drehen und verschieben.
• Fotos, Dateien und das Teilen-Menü anderer Apps führen auch in den Eingang
• Ohne Netz wartet der Scan auf deinem Gerät und geht später raus

PRÜFEN
• Ein Dokument nach dem anderen: übernehmen, bearbeiten, ignorieren oder löschen
• MatPaper schlägt Korrespondent und Empfänger vor, du entscheidest
• Was nie wieder kommen soll, wird gelöscht und gesperrt

FINDEN
• Suche im Titel und im erkannten Text
• Filter nach Schlagwort, Korrespondent, Dokumenttyp, Projekt und Zeitraum
• Archivnummer auf dem Papier scannen, und das Dokument ist da
• Listen und geöffnete Dokumente bleiben ohne Netz auf dem Gerät

IPAD UND WIDGETS
• Auf dem iPad stehen Liste und Dokument nebeneinander
• Widgets zeigen, was im Eingang wartet, und starten einen Scan

DEINE DATEN
• Deine Dokumente gehen nur zu den Servern und NAS, die du selbst verbindest
• Keine Werbung, kein Tracking`,
    shots: {
      '1-documents': ['Alle Briefe an einem Ort', 'Rechnungen, Verträge und Bescheide'],
      '2-scan': ['Hinlegen, scannen, fertig', 'Die Kamera findet das Blatt von selbst'],
      '3-review': ['Kurz prüfen, dann ablegen', 'MatPaper schlägt vor, du entscheidest'],
      '4-search': ['Suchen statt blättern', 'Im Titel und im ganzen Text'],
      '5-document': ['Alles auf einer Seite', 'Betrag, Datum, Absender und das Original'],
      '6-inbox': ['Nichts geht unter', 'Neue Post wartet im Eingang auf dich'],
    },
    ipadShots: { '5-document': null }, // (the iPad shows the document beside the list anyway)
  },
  en: {
    urls: { support: 'https://matthix.de/app-support-en#matpaper', privacy: 'https://matthix.de/app-privacy#matpaper' }, // (instead of the German pages above)
    name: 'MatPaper',
    subtitle: 'Scan and find your letters',
    promotional: 'Invoice, contract, tax letter: scan it with your iPhone, check it in the inbox and find it again in seconds. On your own server or NAS.',
    keywords: 'documents,scanner,archive,invoice,contract,filing,PDF,OCR,paperless,NAS,receipts,DMS,office',
    description: `MatPaper is the app for your own document archive: scan letters, check them, file them and find them again.

WHAT YOU NEED
MatPaper is not a cloud service. The app connects to a MatPaper server you run yourself, or to a library of MatPaper Desktop on your NAS. Read more at github.com/Real-TTX/MatPaper.

SCAN
• The camera finds the sheet, straightens it and takes the page by itself
• Several pages become one PDF. Every page can be cropped, turned and moved.
• Photos, files and the share sheet of other apps lead into the inbox too
• Without a network the scan waits on your device and is sent later

CHECK
• One document after the other: confirm, edit, ignore or delete
• MatPaper suggests the correspondent and the recipient, you decide
• What should never come back is deleted and blocked

FIND
• Search the title and the recognised text
• Filter by tag, correspondent, document type, project and period
• Scan the archive number on the paper, and the document is there
• Lists and opened documents stay on the device without a network

IPAD AND WIDGETS
• On the iPad the list and the document stand side by side
• Widgets show what waits in the inbox and start a scan

YOUR DATA
• Your documents go only to the servers and NAS you connect yourself
• No advertising, no tracking`,
    shots: {
      '1-documents': ['All your letters in one place', 'Invoices, contracts and notices'],
      '2-scan': ['Put it down, scan, done', 'The camera finds the sheet by itself'],
      '3-review': ['A quick check, then filed', 'MatPaper suggests, you decide'],
      '4-search': ['Search, don’t leaf through', 'In the title and in the whole text'],
      '5-document': ['Everything on one page', 'Amount, date, sender and the original'],
      '6-inbox': ['Nothing gets lost', 'New post waits for you in the inbox'],
    },
    ipadShots: { '5-document': null }, // (the iPad shows the document beside the list anyway)
  },
};

const limits = { name: 30, subtitle: 30, promotional: 170, keywords: 100, description: 4000 };

export function check() {
  const problems = [];
  for (const [code, t] of Object.entries(texts)) {
    for (const [field, limit] of Object.entries(limits)) if ([...t[field]].length > limit) problems.push(`${code}.${field}: ${[...t[field]].length} of ${limit}`);
    const taken = new Set(`${t.name} ${t.subtitle}`.toLowerCase().split(/[^\p{L}\p{N}]+/u));
    for (const word of t.keywords.split(',')) if (taken.has(word.toLowerCase())) problems.push(`${code}.keywords: "${word}" is in the name or the subtitle already`);
  }
  if ([...common.reviewNotes].length > 4000) problems.push('reviewNotes');
  return problems;
}

if (process.argv[1]?.endsWith('texts.mjs')) {
  const problems = check();
  if (process.argv[2] === 'json') console.log(JSON.stringify({ common, texts }));
  else for (const [code, t] of Object.entries(texts)) {
    console.log(`\n===== ${code}`);
    for (const field of Object.keys(limits)) console.log(`--- ${field} (${[...t[field]].length}/${limits[field]})\n${t[field]}`);
  }
  if (problems.length) { console.error('\n' + problems.join('\n')); process.exit(1); }
}
