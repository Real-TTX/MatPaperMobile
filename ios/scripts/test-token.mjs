// A token of the device sign-in from a TEST MatPaper, for the screenshots and the walk through the MatPaper app:
//   node scripts/test-token.mjs http://<test-matpaper>:<port> [--seed]
// Signs in with the test account admin@example.com / Start12345 (a fresh MatPaper: the setup page makes it the administrator), with --seed adds
// invented sample letters (PDFs made here: no real document) – most of them filed, three left in the inbox –, then starts a device sign-in of
// `matpaper-ios`, allows it in the web like a person and prints the token. Only for test servers: it types the password of the test account.
const [base, flag] = process.argv.slice(2);
if (!base) {
  console.error('usage: node scripts/test-token.mjs <MatPaper> [--seed]');
  process.exit(2);
}

const user = process.env.MATPAPER_TEST_USER ?? 'admin@example.com';
const password = process.env.MATPAPER_TEST_PASSWORD ?? 'Start12345';
const cookies = new Map();

async function request(path, options = {}) {
  const headers = { ...(options.headers ?? {}), cookie: [...cookies].map(([k, v]) => `${k}=${v}`).join('; ') };
  const response = await fetch(base + path, { ...options, headers, redirect: 'manual' });
  for (const line of response.headers.getSetCookie?.() ?? []) {
    const [pair] = line.split(';');
    const index = pair.indexOf('=');
    cookies.set(pair.slice(0, index), pair.slice(index + 1));
  }
  return response;
}

/** GET a page, then POST its form (with its antiforgery token) with the fields. */
async function submit(path, fields, handler) {
  const page = await request(path);
  const html = await page.text();
  const token = html.match(/name="__RequestVerificationToken"[^>]*value="([^"]+)"/)?.[1];
  if (!token) {
    throw new Error(`no form on ${path} (${page.status})`);
  }
  const body = new URLSearchParams({ ...fields, __RequestVerificationToken: token });
  const target = handler ? `${path}${path.includes('?') ? '&' : '?'}handler=${handler}` : path;
  return request(target, { method: 'POST', body, headers: { 'content-type': 'application/x-www-form-urlencoded' } });
}

const signedIn = async () => (await request('/Account')).status === 200;

if ((await request('/')).headers.get('location')?.includes('/Account/Setup')) {
  await submit('/Account/Setup', {
    'Input.Username': user, 'Input.DisplayName': 'Admin', 'Input.Email': user, 'Input.Password': password, 'Input.ConfirmPassword': password,
  });
}
if (!(await signedIn())) {
  await submit('/Account/Login', { 'Input.Username': user, 'Input.Password': password, 'Input.RememberMe': 'true' });
}
if (!(await signedIn())) {
  throw new Error(`cannot sign in as ${user}`);
}

const start = await (await request('/api/v1/device/start', {
  method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ client: 'matpaper-ios', deviceName: 'MatPaper-Test (Simulator)' }),
})).json();
const allowed = await submit(`/Account/Apps/Link?code=${encodeURIComponent(start.userCode)}`, { Code: start.userCode }, 'Allow');
if (allowed.status >= 400) {
  throw new Error(`allowing the device failed (${allowed.status})`);
}

const poll = await request('/api/v1/device/poll', {
  method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ deviceCode: start.deviceCode }),
});
if (poll.status !== 200) {
  throw new Error(`no token (${poll.status}: ${await poll.text()})`);
}
const { token } = await poll.json();

if (flag === '--seed') {
  // the archive numbers of the paper originals (System → Archive numbers), for the label scanner of the app
  const saved = await submit('/System/ArchiveNumbers', {
    'Setup.Enabled': 'true', 'Setup.AsnPrefix': 'ASN', 'Setup.AsnDigits': '5', 'Setup.SplitAtSeparators': 'true', 'Setup.SeparatorText': 'PATCHT',
  }, 'Save');
  if (saved.status >= 400) {
    throw new Error(`switching the archive numbers on failed (${saved.status})`);
  }
  await seed(token);
}
console.log(token);

// ---------------------------------------------------------------------------------------------------------------------------------------------

/** A one-page PDF with lines of Helvetica (WinAnsi: umlauts and €), the text layer MatPaper reads. */
function pdf(lines) {
  const win = (text) => Buffer.from([...text].map((c) => (c === '€' ? 0x80 : c.charCodeAt(0) < 256 ? c.charCodeAt(0) : 0x3f)));
  const esc = (b) => Buffer.concat([...b].map((x) => (x === 0x28 || x === 0x29 || x === 0x5c ? Buffer.from([0x5c, x]) : Buffer.from([x]))));
  const parts = [Buffer.from('BT\n')];
  let y = 780;
  for (const [size, text] of lines) {
    parts.push(Buffer.from(`/F1 ${size} Tf 1 0 0 1 64 ${y} Tm (`), esc(win(text)), Buffer.from(') Tj\n'));
    y -= size + 10;
  }
  parts.push(Buffer.from('ET\n'));
  const stream = Buffer.concat(parts);
  const objects = [
    Buffer.from('<< /Type /Catalog /Pages 2 0 R >>'),
    Buffer.from('<< /Type /Pages /Kids [3 0 R] /Count 1 >>'),
    Buffer.from('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>'),
    Buffer.from('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>'),
    Buffer.concat([Buffer.from(`<< /Length ${stream.length} >>\nstream\n`), stream, Buffer.from('endstream')]),
  ];
  const chunks = [Buffer.from('%PDF-1.4\n%\xe2\xe3\xcf\xd3\n', 'latin1')];
  const offsets = [];
  let length = chunks[0].length;
  objects.forEach((body, i) => {
    const chunk = Buffer.concat([Buffer.from(`${i + 1} 0 obj\n`), body, Buffer.from('\nendobj\n')]);
    offsets.push(length);
    chunks.push(chunk);
    length += chunk.length;
  });
  const xref = ['xref', `0 ${objects.length + 1}`, '0000000000 65535 f ', ...offsets.map((o) => `${String(o).padStart(10, '0')} 00000 n `)].join('\n');
  chunks.push(Buffer.from(`${xref}\ntrailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${length}\n%%EOF\n`));
  return Buffer.concat(chunks);
}

/** Invented letters: none of them is a real company or person. `inbox` ones stay in the inbox. */
function sampleLetters() { return [
  { file: 'stromabrechnung-2026.pdf', title: 'Stromabrechnung 2026', correspondent: 'Stadtwerke Musterstadt', type: 'Rechnung', tags: ['Haus'], date: '2026-11-14', project: 'Haus', recipient: 'Beispiel Immobilien GmbH',
    lines: ['Stadtwerke Musterstadt', 'Jahresabrechnung Strom 2026', 'Rechnungsnummer 2026-48211', 'Rechnungsdatum 14.11.2026', 'Verbrauch 3.214 kWh', 'Gesamtbetrag 412,80 €'] },
  { file: 'inspektion.pdf', title: 'Inspektion und Ölwechsel', correspondent: 'Autohaus Süd', type: 'Rechnung', tags: ['Auto'], date: '2026-10-02', recipient: 'Muster Handwerk GmbH',
    lines: ['Autohaus Süd', 'Rechnung 77031', 'Inspektion nach Herstellervorgabe', 'Ölwechsel 5W-30', 'Rechnungsbetrag 389,40 €'] },
  { file: 'steuerbescheid-2025.pdf', title: 'Einkommensteuerbescheid 2025', correspondent: 'Finanzamt Musterstadt', type: 'Bescheid', tags: ['Steuer'], date: '2026-09-21', recipient: 'Familie Mustermann',
    lines: ['Finanzamt Musterstadt', 'Bescheid für 2025 über Einkommensteuer', 'Festgesetzt werden', 'Erstattung 1.102,00 €'] },
  { file: 'kfz-versicherung.pdf', title: 'Kfz-Versicherung Beitragsrechnung 2027', correspondent: 'Beispiel Versicherung AG', type: 'Rechnung', tags: ['Auto', 'Versicherung'], date: '2026-11-28', recipient: 'Muster Handwerk GmbH',
    lines: ['Beispiel Versicherung AG', 'Beitragsrechnung 2027', 'Kfz-Haftpflicht und Teilkasko', 'Zu zahlen 642,15 €'] },
  { file: 'zahnarzt.pdf', title: 'Prophylaxe', correspondent: 'Zahnarztpraxis Dr. Beispiel', type: 'Rechnung', tags: ['Gesundheit'], date: '2026-08-12', recipient: 'Familie Mustermann',
    lines: ['Zahnarztpraxis Dr. Beispiel', 'Rechnung 2026/1934', 'Professionelle Zahnreinigung', 'Rechnungsbetrag 96,00 €'] },
  { file: 'mietvertrag.pdf', title: 'Mietvertrag Wohnung', correspondent: 'Hausverwaltung Nord', type: 'Vertrag', tags: ['Haus'], date: '2024-03-01', project: 'Haus', recipient: 'Beispiel Immobilien GmbH',
    lines: ['Hausverwaltung Nord', 'Mietvertrag über Wohnraum', 'Musterweg 12, 3. OG links', 'Beginn 01.03.2024', 'Kaltmiete 780,00 €'] },
  { file: 'mobilfunk-november.pdf', title: 'Mobilfunkrechnung November 2026', correspondent: 'Netzfunk GmbH', type: 'Rechnung', tags: [], date: '2026-12-03', recipient: 'Muster Handwerk GmbH',
    lines: ['Netzfunk GmbH', 'Ihre Rechnung November 2026', 'Tarif Netzfunk M', 'Rechnungsbetrag 24,99 €'] },
  { file: 'gehalt-november.pdf', title: 'Gehaltsabrechnung November 2026', correspondent: 'Beispiel GmbH', type: 'Abrechnung', tags: ['Steuer'], date: '2026-11-30', recipient: 'Familie Mustermann',
    lines: ['Beispiel GmbH', 'Entgeltabrechnung November 2026', 'Gesamtbrutto 4.200,00 €'] },
  { file: 'quittung-baeckerei.pdf', inbox: true,
    // MatPaper suggests two NEW correspondents: the company form and the web address
    lines: ['Bäckerei Sonnenschein GmbH', 'www.sonnenschein-backt.de', 'Quittung', '2 Brötchen, 1 Brot', 'Summe 6,40 €', '09.12.2026'] },
  { file: 'abschlagsplan-2027.pdf', inbox: true,
    // the return-address line: MatPaper suggests the correspondent it HAS; the address field says for whom it is
    lines: ['Stadtwerke Musterstadt', 'Stadtwerke Musterstadt · Hafenstraße 4 · 12345 Musterstadt', 'Muster Handwerk GmbH', 'Werkstraße 8', '12345 Musterstadt', 'Abschlagsplan 2027', 'Monatlicher Abschlag 38,00 €', 'Erste Fälligkeit 15.01.2027'] },
  { file: 'lieferschein.pdf', inbox: true,
    // only a name somewhere in the text: MatPaper is not sure
    lines: ['Paketdienst Schnell', 'Lieferschein 55-1203', 'Zugestellt am 08.12.2026', 'Abgegeben im Lager von Beispiel Immobilien'] },
]; }

/** For whom the letters are: two companies and the family, invented too. What a letter of theirs gets in the inbox (`tags`, `project`) MatPaper sets by itself. */
function sampleRecipients() { return [
  { name: 'Muster Handwerk GmbH', kind: 'company', otherNames: ['Muster Handwerk'], address: 'Werkstraße 8\n12345 Musterstadt', emails: ['@muster-handwerk.example'], tags: ['Handwerk'] },
  { name: 'Beispiel Immobilien GmbH', kind: 'company', otherNames: ['Beispiel Immobilien'], address: 'Marktplatz 3\n12345 Musterstadt', tags: ['Immobilien'], project: 'Haus' },
  { name: 'Familie Mustermann', kind: 'person', otherNames: ['Max Mustermann', 'Erika Mustermann'], address: 'Musterweg 12\n12345 Musterstadt', tags: ['Privat'] },
]; }

async function seed(token) {
  const samples = sampleLetters();
  const api = async (path, options = {}) => {
    const response = await fetch(`${base}/api/v1/${path}`, { ...options, headers: { authorization: `Bearer ${token}`, ...(options.headers ?? {}) } });
    const text = await response.text();
    if (!response.ok) {
      throw new Error(`${options.method ?? 'GET'} ${path}: ${response.status} ${text}`);
    }
    return text ? JSON.parse(text) : null;
  };
  const json = (method, body) => ({ method, headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });

  const existing = await api('documents?view=web&review=any&pageSize=500');
  const seeded = existing.total > 0;

  // a fresh MatPaper has no storage location: filing needs one (System → Storage locations, as a person makes it)
  if ((await api('storage-locations')).length === 0) {
    const saved = await submit('/System/StorageLocations/Edit', {
      'Input.Name': 'Archiv', 'Input.Kind': '0', 'Input.RootPath': '/storage/archiv', 'Input.PathTemplate': '{Correspondent}/{Year}/{Title}{Ext}', 'Input.IsDefault': 'true',
    });
    console.error(`storage location: ${saved.status}`);
  }

  const projects = await api('projects');
  if (!projects.some((p) => p.name === 'Haus')) {
    await api('projects', json('POST', { name: 'Haus', color: '#268538' }));
  }
  for (const [name, color] of [['Haus', '#268538'], ['Auto', '#2f6fbf'], ['Steuer', '#c0392b'], ['Versicherung', '#8e44ad'], ['Gesundheit', '#16a085'],
    ['Handwerk', '#d35400'], ['Immobilien', '#2c7a7b'], ['Privat', '#7f5539']]) {
    await api('tags', json('POST', { name, color })).catch(() => {});
  }

  // the recipients, before the first letter: MatPaper recognises them in it (one that is there stays as it is)
  const recipients = {};
  if ((await api('me')).features?.includes('recipients')) {
    const [known, tags, all] = [await api('recipients'), await api('tags'), await api('projects')];
    for (const { tags: names, project, ...recipient } of sampleRecipients()) {
      recipients[recipient.name] = (known.find((r) => r.name === recipient.name) ?? await api('recipients', json('POST', {
        ...recipient, tagIds: tags.filter((t) => names.includes(t.name)).map((t) => t.id), projectId: all.find((p) => p.name === project)?.id,
      }))).id;
    }
    console.error(`recipients: ${Object.keys(recipients).join(', ')}`);
  }

  // every letter that is not there yet (by its file name): a letter changed here is deleted on the test MatPaper and seeded again
  const missing = samples.filter((s) => !existing.items.some((d) => d.fileName === s.file));
  for (const sample of missing) {
    const form = new FormData();
    form.append('file', new Blob([pdf(sample.lines.map((line, i) => [i === 0 ? 18 : 12, line]))], { type: 'application/pdf' }), sample.file);
    if (!sample.inbox) {
      form.append('correspondent', sample.correspondent);
      form.append('type', sample.type);
      for (const tag of sample.tags) form.append('tag', tag);
      if (sample.project) form.append('project', sample.project);
      form.append('title', sample.title);
      form.append('createNames', 'true');
    }
    const answer = await api('documents', { method: 'POST', body: form });
    sample.id = answer.documents?.[0]?.id;
    console.error(`${sample.file}: ${answer.documents?.[0]?.status} ${sample.id ?? ''}`);
  }

  if (seeded) {
    for (const sample of samples.filter((s) => !missing.includes(s))) {
      const doc = existing.items.find((d) => d.fileName === sample.file);
      sample.id = doc?.review === 'pending' ? doc.id : undefined;
    }
  }

  // filing waits until MatPaper has read the text
  for (const sample of samples.filter((s) => !s.inbox && s.id)) {
    for (let i = 0; i < 60; i++) {
      const doc = await api(`documents/${sample.id}`);
      if (doc.processing !== 'queued' && doc.processing !== 'running') break;
      await new Promise((r) => setTimeout(r, 1000));
    }
    await api(`documents/${sample.id}`, json('PATCH', { title: sample.title, date: sample.date, review: 'reviewed' }));
  }

  // the filed letters carry the labels ASN 00001 … in their order (the label scanner's fake camera shows ASN00003)
  const filed = samples.filter((s) => !s.inbox);
  const all = await api('documents?view=web&review=any&pageSize=500');
  for (const [index, sample] of filed.entries()) {
    const doc = all.items.find((d) => d.fileName === sample.file || d.id === sample.id);
    if (doc && doc.archiveSerialNumber !== index + 1) {
      await api(`documents/${doc.id}`, json('PATCH', { archiveSerialNumber: index + 1 }));
    }
    const recipient = recipients[sample.recipient];
    if (doc && recipient && doc.recipient?.id !== recipient) {
      await api(`documents/${doc.id}`, json('PATCH', { recipient }));
    }
  }
  console.error(`archive numbers: ASN 00001 – ${String(filed.length).padStart(5, '0')}`);

  // MatPaper's tasks for the tab Aufgaben (an administrator): a folder rule that runs (its folder is empty), a mailbox rule switched off (an
  // invented server: its run fails – the history shows a failure), a backup; each run once for the history
  const me = await api('me');
  if (me.features?.includes('tasks') && (await api('tasks/imports')).length === 0) {
    const folder = await api('tasks/imports', json('POST', { name: 'Scanner Flur', type: 'filesystem', enabled: true, cron: '*/15 * * * *',
      filesystem: { sourcePath: '/data/scanner', pattern: '*.pdf', recursive: false, postAction: 'none' } }));
    const mail = await api('tasks/imports', json('POST', { name: 'Rechnungen Postfach', type: 'imap', enabled: false, cron: '0 8 * * *',
      mail: { host: 'imap.example.com', port: 993, useSsl: true, username: 'rechnungen@example.com', password: 'invented', folder: 'INBOX',
              fromFilter: 'rechnung@, billing@', postAction: 'none' } }));
    const backup = await api('tasks/exports', json('POST', { name: 'Nachts sichern', type: 'backup', enabled: true, cron: '0 3 * * *',
      backup: { targetPath: '/data/backup', includeConfig: true, includeDocuments: false, retention: 3 } }));
    await api(`tasks/imports/${folder.id}/run`, { method: 'POST' });
    await api(`tasks/imports/${mail.id}/run`, { method: 'POST' });
    await api(`tasks/exports/${backup.id}/run`, { method: 'POST' });
    console.error('tasks: two import rules, a backup');
  }
  console.error('seeded');
}
