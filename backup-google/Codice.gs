// Backup Gestionale — Google Apps Script sull'account Google di Fabio (https://script.google.com, progetto "Backup Gestionale").
// Ogni notte tra le 3 e le 4 salva tutto il database nella cartella "Backup Gestionale" di Google Drive.
// Da v237 scrive anche com'è andata in /backup_info: il gestionale lo mostra sotto «💾 Backup» nel menu.
// Questo file è solo una copia di riferimento: lo script vero è quello su script.google.com.
const DB_URL = 'https://motogaragemarcello-18f47-default-rtdb.europe-west1.firebasedatabase.app';
const CARTELLA = 'Backup Gestionale';
const GIORNI_DA_TENERE = 30;
const MESI_DA_TENERE = 12;

function installa() {
  ScriptApp.getProjectTriggers().forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('backupGiornaliero').timeBased().everyDays(1).atHour(3).create();
  backupGiornaliero();
}

function backupGiornaliero() {
  const inizio = Date.now();
  try {
    const risposta = UrlFetchApp.fetch(DB_URL + '/.json?access_token=' + ScriptApp.getOAuthToken(), { muteHttpExceptions: true });
    if (risposta.getResponseCode() !== 200) {
      throw new Error('Firebase ha risposto ' + risposta.getResponseCode() + ': ' + risposta.getContentText().slice(0, 300));
    }
    const testo = risposta.getContentText();
    const lavori = contaVoci((JSON.parse(testo) || {}).db);
    if (lavori === 0) throw new Error('Il database risulta senza lavori: backup non salvato, quelli vecchi restano intatti.');

    const cartella = trovaCartella();
    const nome = 'backup_' + Utilities.formatDate(new Date(), 'Europe/Rome', 'yyyy-MM-dd_HHmm') + '.json';
    cartella.createFile(Utilities.newBlob(testo, 'application/json', nome));
    console.log('Salvato ' + nome + ': ' + lavori + ' lavori, ' + (testo.length / 1048576).toFixed(1) + ' MB');

    const props = PropertiesService.getScriptProperties();
    const prima = Number(props.getProperty('lavori') || 0);
    props.setProperty('lavori', String(lavori));
    if (prima && lavori < prima * 0.9) {
      avvisa('⚠️ Gestionale: sono spariti dei lavori',
        'Nel backup precedente c\'erano ' + prima + ' lavori, in quello di oggi ' + lavori + '.\n' +
        'Se non li hai cancellati tu, avvisa subito: i backup degli ultimi ' + GIORNI_DA_TENERE +
        ' giorni sono nella cartella "' + CARTELLA + '" su Google Drive.');
    }
    eliminaVecchi(cartella);
    segnaEsito({ esito: 'ok', ultimo_ok: inizio, ultimo_tentativo: inizio, lavori: lavori, mb: Number((testo.length / 1048576).toFixed(1)), errore: null });
  } catch (e) {
    segnaEsito({ esito: 'errore', ultimo_tentativo: inizio, errore: String(e.message || e).slice(0, 300) });
    avvisa('❌ Backup gestionale NON riuscito', 'Errore: ' + e.message);
    throw e;
  }
}

// Scrive nel gestionale com'è andato il backup (riquadro sotto «💾 Backup» nel menu). Se non riesce, il backup resta valido.
function segnaEsito(dati) {
  try {
    const r = UrlFetchApp.fetch(DB_URL + '/backup_info.json?access_token=' + ScriptApp.getOAuthToken(), {
      method: 'patch', contentType: 'application/json', payload: JSON.stringify(dati), muteHttpExceptions: true,
    });
    if (r.getResponseCode() !== 200) console.log('Esito non scritto nel gestionale: ' + r.getResponseCode() + ' ' + r.getContentText().slice(0, 200));
  } catch (e) {
    console.log('Esito non scritto nel gestionale: ' + e.message);
  }
}

function contaVoci(x) {
  if (!x) return 0;
  return Array.isArray(x) ? x.filter(Boolean).length : Object.keys(x).length;
}

function trovaCartella() {
  const it = DriveApp.getFoldersByName(CARTELLA);
  return it.hasNext() ? it.next() : DriveApp.createFolder(CARTELLA);
}

function eliminaVecchi(cartella) {
  const ora = Date.now();
  const files = cartella.getFiles();
  while (files.hasNext()) {
    const f = files.next();
    const giorni = (ora - f.getDateCreated().getTime()) / 86400000;
    const primoDelMese = /^backup_\d{4}-\d{2}-01_/.test(f.getName());
    if (giorni > GIORNI_DA_TENERE && !(primoDelMese && giorni < MESI_DA_TENERE * 31)) f.setTrashed(true);
  }
}

function avvisa(oggetto, testo) {
  MailApp.sendEmail(Session.getEffectiveUser().getEmail(), oggetto, testo);
}
