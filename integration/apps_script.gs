// Dán đè vào Apps Script rồi: Triển khai > Quản lý bản triển khai > Sửa (bút chì) > Phiên bản: "Phiên bản mới" > Triển khai.
// (Không tạo bản triển khai mới -> URL giữ nguyên.) KEY vẫn nằm ở Thuộc tính tập lệnh, KHÔNG ghi vào code.
// Tuần 10: ngoài nhật ký, script còn nhận thay đổi danh mục từ web (thêm, sửa, ngừng bán, xoá) và ghi vào tab danh_muc.
var CATALOG_COLS = ['ma_mau', 'ten', 'gia', 'kich_thuoc', 'con_hang', 'so_luong', 'ngung_ban'];

function colIndex_(hdr, name) {
  for (var i = 0; i < hdr.length; i++) {
    if (String(hdr[i]).trim().toLowerCase() === name) return i + 1;
  }
  return 0;
}

function syncProduct_(ss, d) {
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    var sh = ss.getSheetByName('danh_muc') || ss.insertSheet('danh_muc');
    if (sh.getLastRow() === 0) sh.appendRow(CATALOG_COLS);
    var hdr = sh.getRange(1, 1, 1, Math.max(sh.getLastColumn(), 1)).getValues()[0];
    var idx = {};
    CATALOG_COLS.forEach(function (c) {
      var k = colIndex_(hdr, c);
      if (!k) { k = hdr.length + 1; sh.getRange(1, k).setValue(c); hdr.push(c); }
      idx[c] = k;
    });
    var last = sh.getLastRow();
    var ids = last > 1 ? sh.getRange(2, idx.ma_mau, last - 1, 1).getValues() : [];
    var row = 0;
    for (var i = 0; i < ids.length; i++) {
      if (String(ids[i][0]).trim() === d.ma_mau) { row = i + 2; break; }
    }
    if (d.loai === 'san_pham_xoa') {                  // xoá mẫu: xoá hàng của mẫu đó
      if (row) sh.deleteRow(row);
      return;
    }
    if (!row) {                                        // mẫu mới: thêm hàng cuối
      row = last + 1;
      sh.getRange(row, idx.ma_mau).setNumberFormat('@').setValue(d.ma_mau);
    }
    sh.getRange(row, idx.ten).setValue(d.ten || '');
    sh.getRange(row, idx.gia).setNumberFormat('@').setValue(d.gia || '');
    sh.getRange(row, idx.kich_thuoc).setValue(d.kich_thuoc || '');
    sh.getRange(row, idx.con_hang).setValue(d.con_hang || '');
    var q = String(d.so_luong === undefined || d.so_luong === null ? '' : d.so_luong).trim();
    sh.getRange(row, idx.so_luong).setValue(/^\d+$/.test(q) ? Number(q) : '');
    sh.getRange(row, idx.ngung_ban).setValue(d.ngung_ban || '');
  } finally {
    lock.releaseLock();
  }
}

function doPost(e) {
  var d = JSON.parse(e.postData.contents);
  var key = PropertiesService.getScriptProperties().getProperty('KEY');
  if (!key || d.key !== key) {
    return ContentService.createTextOutput(JSON.stringify({ok: false, error: 'sai khoa'}))
      .setMimeType(ContentService.MimeType.JSON);
  }
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  if (d.loai === 'san_pham' || d.loai === 'san_pham_xoa') {   // thay đổi danh mục từ web
    if (!d.ma_mau) {
      return ContentService.createTextOutput(JSON.stringify({ok: false, error: 'thieu ma_mau'}))
        .setMimeType(ContentService.MimeType.JSON);
    }
    syncProduct_(ss, d);
  } else if (d.loai === 'phan_hoi') {                // tính năng #3: phản hồi đúng/sai
    var fb = ss.getSheetByName('phan_hoi') || ss.insertSheet('phan_hoi');
    if (fb.getLastRow() === 0) {
      fb.appendRow(['thoi_gian', 'search_id', 'ket_luan', 'top1_luc_do', 'ma_dung', 'hang_ma_dung']);
    }
    fb.appendRow([d.time, d.search_id, d.verdict, d.top1, d.true_product, d.rank_that]);
  } else {
    var sh = ss.getSheetByName('nhat_ky') || ss.insertSheet('nhat_ky');
    if (sh.getLastRow() === 0) {
      sh.appendRow(['thoi_gian', 'ten_file', 'top1', 'diem_top1', 'ms', 'nguon_danh_muc']);
    }
    sh.appendRow([d.time, d.file, d.top1, d.score, d.ms, d.catalog]);
  }
  return ContentService.createTextOutput(JSON.stringify({ok: true}))
    .setMimeType(ContentService.MimeType.JSON);
}
