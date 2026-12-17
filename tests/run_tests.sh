#!/bin/bash

# Pardus FileGuard
# İzole ve güvenli izin denetimi test betiği

set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SAMPLE_DIR="$SCRIPT_DIR/sample_files"

PASS_COUNT=0
FAIL_COUNT=0

# Testler gerçek logs/ ve reports/ klasörlerine yazmasın diye izole ortam oluştur
TEST_ENV_DIR="$(mktemp -d 2>/dev/null)" || {
    printf '[FAIL] Geçici test ortamı oluşturulamadı.\n' >&2
    exit 1
}

TEST_LOG_DIR="$TEST_ENV_DIR/logs"
TEST_REPORT_DIR="$TEST_ENV_DIR/reports"
TEST_BASELINE_DIR="$TEST_ENV_DIR/baselines"

cleanup_test_env() {
    if [[ -n "${TEST_ENV_DIR:-}" && -d "$TEST_ENV_DIR" ]]; then
        chmod -R u+rwx "$TEST_ENV_DIR" 2>/dev/null || true
        rm -rf -- "$TEST_ENV_DIR"
    fi
}
trap cleanup_test_env EXIT INT TERM

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '[PASS] %s\n' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '[FAIL] %s\n' "$1" >&2
}

assert_eq() {
    local actual="$1"
    local expected="$2"
    local desc="$3"

    if [[ "$actual" == "$expected" ]]; then
        pass "$desc"
    else
        fail "$desc (beklenen: '$expected', gelen: '$actual')"
    fi
}

run_main() {
    LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$TEST_REPORT_DIR" BASELINE_DIR="$TEST_BASELINE_DIR" "$REPO_ROOT/main.sh" "$@"
}

# 1. Örnek test dosyalarının izinlerini ayarla (yalnızca tests/sample_files içinde)
chmod 644 "$SAMPLE_DIR/normal.txt"
chmod 666 "$SAMPLE_DIR/public.txt"
chmod 666 "$SAMPLE_DIR/acik dosya.txt"
chmod 755 "$SAMPLE_DIR/script.sh"
chmod 755 "$SAMPLE_DIR/yedek_al"
chmod 755 "$SAMPLE_DIR/yardimci betik.py"
chmod 644 "$SAMPLE_DIR/pasif_betik.sh"
chmod 755 "$SAMPLE_DIR/veri.dat"
chmod 644 "$SAMPLE_DIR/alt dizin/not.txt"

# 2. --scan ile sample_files taraması (temel senaryo)
output="$(run_main --scan "$SAMPLE_DIR" 2>&1)"
status=$?
assert_eq "$status" "0" "--scan geçerli dizinde 0 dönmeli"

if printf '%s\n' "$output" | grep -q "Herkese yazılabilir dosyalar: 2"; then
    pass "Herkese yazılabilir dosya sayısı doğru (2)"
else
    fail "Herkese yazılabilir dosya sayısı beklenen 2 değil"
fi

if printf '%s\n' "$output" | grep -q "Sahibi olmayan dosyalar: 0"; then
    pass "Sahibi olmayan dosya sayısı doğru (0)"
else
    fail "Sahibi olmayan dosya sayısı beklenen 0 değil"
fi

if printf '%s\n' "$output" | grep -q "Çalıştırılabilir betikler: 3"; then
    pass "Çalıştırılabilir betik sayısı doğru (3: script.sh, yedek_al, yardimci betik.py)"
else
    fail "Çalıştırılabilir betik sayısı beklenen 3 değil"
fi

if printf '%s\n' "$output" | grep -q "acik dosya.txt"; then
    pass "Boşluklu herkese yazılabilir dosya tespit edildi"
else
    fail "Boşluklu herkese yazılabilir dosya tespit edilemedi"
fi

if printf '%s\n' "$output" | grep -q "yedek_al"; then
    pass "Uzantısız shebang betiği tespit edildi"
else
    fail "Uzantısız shebang betiği tespit edilemedi"
fi

if printf '%s\n' "$output" | grep -q "yardimci betik.py"; then
    pass "Boşluklu .py shebang betiği tespit edildi"
else
    fail "Boşluklu .py shebang betiği tespit edilemedi"
fi

if printf '%s\n' "$output" | grep -q "pasif_betik.sh"; then
    fail "Çalıştırma izni olmayan pasif_betik.sh yanlışlıkla betik sayıldı"
else
    pass "Çalıştırma izni olmayan pasif_betik.sh hariç tutuldu"
fi

if printf '%s\n' "$output" | grep -q "veri.dat"; then
    fail "Betik olmayan veri.dat yanlışlıkla betik sayıldı"
else
    pass "Betik olmayan veri.dat hariç tutuldu"
fi

# 3. Rapor içeriği, sayısal UID/GID ve güvenli izin kontrolü (K4)
report_line="$(printf '%s\n' "$output" | grep '^Rapor kaydedildi: ' || true)"
report_file="${report_line#Rapor kaydedildi: }"
if [[ -n "$report_file" && -f "$report_file" ]]; then
    pass "Zaman damgalı rapor dosyası izole dizinde oluşturuldu: $(basename -- "$report_file")"

    if grep -q "HERKESE YAZILABİLİR DOSYALAR (2)" "$report_file" \
        && grep -q "ÇALIŞTIRILABİLİR BETİKLER (3)" "$report_file" \
        && grep -q "^----------------------------------------$" "$report_file" \
        && grep -Eq '\([0-9]+\):.*?\([0-9]+\)' "$report_file"; then
        pass "Rapor içeriği, biçimlendirmesi ve sayısal UID/GID bilgisi doğrulandı"
    else
        fail "Rapor içeriğinde beklenen bölümler veya UID/GID bilgisi eksik"
    fi

    report_dir_perm="$(stat -c '%a' -- "$TEST_REPORT_DIR")"
    report_file_perm="$(stat -c '%a' -- "$report_file")"
    assert_eq "$report_dir_perm" "700" "Rapor dizini 700 izinleriyle oluşturulmalı"
    assert_eq "$report_file_perm" "600" "Rapor dosyası 600 izinleriyle oluşturulmalı"
else
    fail "Rapor dosyası oluşturulamadı"
fi

if [[ -s "$TEST_LOG_DIR/fileguard.log" ]]; then
    pass "Log dosyası izole dizinde oluşturuldu ve kayıt yazıldı"
    log_dir_perm="$(stat -c '%a' -- "$TEST_LOG_DIR")"
    log_file_perm="$(stat -c '%a' -- "$TEST_LOG_DIR/fileguard.log")"
    assert_eq "$log_dir_perm" "700" "Log dizini 700 izinleriyle oluşturulmalı"
    assert_eq "$log_file_perm" "600" "Log dosyası 600 izinleriyle oluşturulmalı"
else
    fail "Log dosyası bulunamadı veya boş"
fi

# 4. Aynı saniye içinde birden fazla rapor oluşturma testi (K3)
burst_report_dir="$TEST_ENV_DIR/burst_reports"
LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$burst_report_dir" "$REPO_ROOT/main.sh" --scan "$SAMPLE_DIR" >/dev/null 2>&1
LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$burst_report_dir" "$REPO_ROOT/main.sh" --scan "$SAMPLE_DIR" >/dev/null 2>&1
burst_count="$(find "$burst_report_dir" -maxdepth 1 -type f -name 'scan_report_*.txt' | wc -l)"
assert_eq "$burst_count" "2" "Aynı saniyede ardışık iki tarama 2 benzersiz rapor üretmeli"

# 5. Sembolik bağlantı senaryoları (K2 & O5)
sym_root="$TEST_ENV_DIR/symlink_case"
outside_dir="$TEST_ENV_DIR/outside_secret"
mkdir -p "$sym_root/real_dir" "$outside_dir"
printf 'disaridaki acik dosya\n' > "$outside_dir/disari.txt"
chmod 666 "$outside_dir/disari.txt"
printf 'icerideki acik dosya\n' > "$sym_root/real_dir/iceri.txt"
chmod 666 "$sym_root/real_dir/iceri.txt"
printf 'echo buyuk harf uzanti\n' > "$sym_root/real_dir/YEDEK.SH"
chmod 755 "$sym_root/real_dir/YEDEK.SH"
ln -s "$outside_dir" "$sym_root/real_dir/disari_link"
ln -s "$sym_root/real_dir" "$sym_root/real_dir/dongu_link"
ln -s "$sym_root/real_dir" "$sym_root/hedef_link"
ln -s "$sym_root/yok_olan_hedef" "$sym_root/bozuk_link"

sym_out="$(run_main --scan "$sym_root/hedef_link" 2>&1)"
sym_status=$?
assert_eq "$sym_status" "0" "Sembolik bağlantı olan hedef dizin başarıyla taranmalı"

if printf '%s\n' "$sym_out" | grep -q "Herkese yazılabilir dosyalar: 1" \
    && printf '%s\n' "$sym_out" | grep -q "iceri.txt" \
    && ! printf '%s\n' "$sym_out" | grep -q "disari.txt"; then
    pass "Hedef symlink takip edildi, dizin dışına çıkan ve döngü oluşturan symlink'ler izlenmedi"
else
    fail "Sembolik bağlantı tarama sonucu beklenenden farklı"
fi

if printf '%s\n' "$sym_out" | grep -q "Çalıştırılabilir betikler: 1" \
    && printf '%s\n' "$sym_out" | grep -q "YEDEK.SH"; then
    pass "Büyük harfli betik uzantısı (.SH) doğru tespit edildi"
else
    fail "Büyük harfli betik uzantısı (.SH) tespit edilemedi"
fi

broken_out="$(run_main --scan "$sym_root/bozuk_link" 2>&1)"
broken_status=$?
assert_eq "$broken_status" "1" "Bozuk sembolik bağlantı 1 dönmeli"
if printf '%s\n' "$broken_out" | grep -q "Bozuk veya döngüsel sembolik bağlantı"; then
    pass "Bozuk sembolik bağlantı için açıklayıcı hata mesajı üretildi"
else
    fail "Bozuk sembolik bağlantı hata mesajı beklenenden farklı"
fi

# is_executable_script tekil çağrısında 644 dosyaya işaret eden symlink testi (O5)
ln -s "$SAMPLE_DIR/pasif_betik.sh" "$sym_root/pasif_link.sh"
if (
    # shellcheck source=core/permissions.sh
    source "$REPO_ROOT/core/permissions.sh"
    is_executable_script "$sym_root/pasif_link.sh"
); then
    fail "Pasif betiğe işaret eden symlink yanlışlıkla çalıştırılabilir sayıldı"
else
    pass "Pasif betiğe işaret eden symlink doğru şekilde reddedildi"
fi

# 6. Olmayan dizin ve hatalı CLI parametreleri (O6)
err_out="$(run_main --scan "/olmayan/bir/dizin/test" 2>&1)"
err_status=$?
assert_eq "$err_status" "1" "Olmayan dizinde hata kodu 1 dönmeli"
if printf '%s\n' "$err_out" | grep -q "HATA: Dizin bulunamadı"; then
    pass "Olmayan dizin için uygun hata mesajı üretildi"
else
    fail "Olmayan dizin hata mesajı beklenenden farklı: $err_out"
fi

missing_out="$(run_main --scan 2>&1)"
missing_status=$?
assert_eq "$missing_status" "1" "Eksik dizin parametresinde hata kodu 1 dönmeli"
if printf '%s\n' "$missing_out" | grep -q "hedef dizin belirtilmelidir"; then
    pass "Eksik dizin parametresi için açıklayıcı hata mesajı üretildi"
else
    fail "Eksik dizin hata mesajı beklenenden farklı"
fi

extra_out="$(run_main --scan "$SAMPLE_DIR" "/fazladan/arguman" 2>&1)"
extra_status=$?
assert_eq "$extra_status" "1" "Fazladan --scan argümanında hata kodu 1 dönmeli"
if printf '%s\n' "$extra_out" | grep -q "yalnızca tek bir hedef dizin kabul eder"; then
    pass "Fazladan --scan argümanı için açıklayıcı hata mesajı üretildi"
else
    fail "Fazladan --scan argümanı mesajı beklenenden farklı"
fi

extra_help_out="$(run_main --help fazladan 2>&1)"
extra_help_status=$?
assert_eq "$extra_help_status" "1" "--help ek argüman aldığında hata kodu 1 dönmeli"
if printf '%s\n' "$extra_help_out" | grep -q "ek argüman kabul etmez"; then
    pass "--help ek argüman reddi doğrulandı"
else
    fail "--help ek argüman hata mesajı beklenenden farklı"
fi

# 7. Erişim izni olmayan dizin ve okunamayan betik testi (K1 & O1)
perm_case_dir="$TEST_ENV_DIR/perm_case"
mkdir -p "$perm_case_dir/kapali dizin"
printf '#!/bin/bash\necho gizli\n' > "$perm_case_dir/okunamaz_betik"
chmod 111 "$perm_case_dir/okunamaz_betik"
chmod 000 "$perm_case_dir/kapali dizin"

perm_out="$(run_main --scan "$perm_case_dir" 2>&1)"
perm_status=$?
assert_eq "$perm_status" "2" "Erişim engeli olan taramada kısmi çıkış kodu 2 dönmeli"

if printf '%s\n' "$perm_out" | grep -q "UYARI: Erişim izni hatası"; then
    pass "Erişilemeyen dizin için uyarı üretildi"
else
    fail "Erişilemeyen dizin için uyarı üretilmedi"
fi

if printf '%s\n' "$perm_out" | grep -q "Dosya okunamadı (erişim izni yok)"; then
    pass "Okunamayan çalıştırılabilir dosya için uyarı üretildi"
else
    fail "Okunamayan çalıştırılabilir dosya için uyarı üretilmedi"
fi

if printf '%s\n' "$perm_out" | grep -q "Tarama kısmi olarak tamamlandı"; then
    pass "Kısmi tarama durumu kullanıcıya açıkça bildirildi"
else
    fail "Kısmi tarama mesajı gösterilmedi"
fi

# 8. Dinamik LOG_DIR değişimi testi
dyn_log_dir="$TEST_ENV_DIR/dinamik_log"
if (
    # shellcheck source=core/logger.sh
    source "$REPO_ROOT/core/logger.sh"
    LOG_DIR="$dyn_log_dir"
    log_info "Dinamik log dizini testi"
) && [[ -s "$dyn_log_dir/fileguard.log" ]]; then
    pass "LOG_DIR sonradan değiştirildiğinde yeni dizine doğru log yazıldı"
else
    fail "Dinamik LOG_DIR değişimi çalışmadı"
fi

# 9. Yapılandırma dosyası (config/settings.conf) testi
cfg_case_dir="$TEST_ENV_DIR/config_case"
cfg_scan_dir="$cfg_case_dir/scan_target"
cfg_rep_dir="$cfg_case_dir/custom_reports"
cfg_file="$cfg_case_dir/custom.conf"
mkdir -p "$cfg_scan_dir"
printf 'print("merhaba")\n' > "$cfg_scan_dir/ozel.lua"
chmod 755 "$cfg_scan_dir/ozel.lua"
cat > "$cfg_file" <<EOF
# Özel test yapılandırması
DEFAULT_REPORT_DIR="$cfg_rep_dir"
SCRIPT_EXTENSIONS="sh lua"
EOF

cfg_out="$(CONFIG_FILE="$cfg_file" LOG_DIR="$TEST_LOG_DIR" "$REPO_ROOT/main.sh" --scan "$cfg_scan_dir" 2>&1)"
cfg_status=$?
assert_eq "$cfg_status" "0" "Özel config dosyası ile --scan 0 dönmeli"
if printf '%s\n' "$cfg_out" | grep -q "Çalıştırılabilir betikler: 1" \
    && printf '%s\n' "$cfg_out" | grep -q "ozel.lua" \
    && [[ -d "$cfg_rep_dir" ]]; then
    pass "config/settings.conf içindeki SCRIPT_EXTENSIONS ve DEFAULT_REPORT_DIR doğru uygulandı"
else
    fail "Özel yapılandırma değerleri uygulanamadı"
fi

# 10. SHA-256 Bütünlük Denetimi (--baseline ve --verify) testleri
int_dir="$TEST_ENV_DIR/integrity_target"
mkdir -p "$int_dir/alt klasor"
printf 'birinci dosya icerigi\n' > "$int_dir/dosya1.txt"
printf 'bosluklu dosya icerigi\n' > "$int_dir/bosluklu dosya.txt"
printf 'alt klasor icerigi\n' > "$int_dir/alt klasor/not.txt"

base_out="$(run_main --baseline "$int_dir" 2>&1)"
base_status=$?
assert_eq "$base_status" "0" "--baseline geçerli dizinde 0 dönmeli"

base_line="$(printf '%s\n' "$base_out" | grep '^Temel çizgi dosyası: ' || true)"
base_file="${base_line#Temel çizgi dosyası: }"
if [[ -n "$base_file" && -f "$base_file" ]]; then
    pass "SHA-256 temel çizgi dosyası oluşturuldu: $(basename -- "$base_file")"
    assert_eq "$(stat -c '%a' -- "$TEST_BASELINE_DIR")" "700" "Temel çizgi dizini 700 izinli olmalı"
    assert_eq "$(stat -c '%a' -- "$base_file")" "600" "Temel çizgi dosyası 600 izinli olmalı"
else
    fail "SHA-256 temel çizgi dosyası oluşturulamadı"
fi

# Aynı saniyede ikinci temel çizgi çakışmamalı
run_main --baseline "$int_dir" >/dev/null 2>&1
base_count="$(find "$TEST_BASELINE_DIR" -maxdepth 1 -type f -name '*.sha256' | wc -l)"
assert_eq "$base_count" "2" "Aynı saniyede iki --baseline çağrısı 2 benzersiz dosya üretmeli"

# Değişiklik yokken doğrulama -> 0
ok_verify_out="$(run_main --verify "$int_dir" "$base_file" 2>&1)"
ok_verify_status=$?
assert_eq "$ok_verify_status" "0" "Değişiklik yokken --verify 0 dönmeli"
if printf '%s\n' "$ok_verify_out" | grep -q "Doğrulanan (sağlam) dosyalar: 3" \
    && printf '%s\n' "$ok_verify_out" | grep -q "Tüm dosyalar sağlam"; then
    pass "Değişmeyen dizinde 3 dosya sağlam olarak doğrulandı"
else
    fail "Sağlam bütünlük doğrulama çıktısı beklenenden farklı"
fi

# Dosya değiştir, dosya sil, yeni dosya ekle -> 3
printf 'degistirilmis icerik!\n' > "$int_dir/bosluklu dosya.txt"
rm -f -- "$int_dir/alt klasor/not.txt"
printf 'yeni eklenen dosya\n' > "$int_dir/yeni_dosya.txt"

chg_verify_out="$(run_main --verify "$int_dir" "$base_file" 2>&1)"
chg_verify_status=$?
assert_eq "$chg_verify_status" "3" "Değişiklik tespit edildiğinde --verify 3 dönmeli"
if printf '%s\n' "$chg_verify_out" | grep -q "Değiştirilen dosyalar: 1" \
    && printf '%s\n' "$chg_verify_out" | grep -q "bosluklu dosya.txt" \
    && printf '%s\n' "$chg_verify_out" | grep -q "Silinen dosyalar: 1" \
    && printf '%s\n' "$chg_verify_out" | grep -q "alt klasor/not.txt" \
    && printf '%s\n' "$chg_verify_out" | grep -q "Yeni eklenen dosyalar: 1" \
    && printf '%s\n' "$chg_verify_out" | grep -q "yeni_dosya.txt"; then
    pass "Değiştirilen, silinen ve yeni eklenen dosyaların tamamı doğru tespit edildi"
else
    fail "Bütünlük değişiklik tespiti eksik veya hatalı"
fi

int_rep_line="$(printf '%s\n' "$chg_verify_out" | grep '^Rapor kaydedildi: ' || true)"
int_rep_file="${int_rep_line#Rapor kaydedildi: }"
if [[ -n "$int_rep_file" && -f "$int_rep_file" ]] \
    && grep -q "DEĞİŞTİRİLEN DOSYALAR (1)" "$int_rep_file" \
    && grep -q "SİLİNEN DOSYALAR (1)" "$int_rep_file" \
    && grep -q "YENİ EKLENEN DOSYALAR (1)" "$int_rep_file"; then
    pass "Bütünlük doğrulama raporu doğru içerikle oluşturuldu"
    assert_eq "$(stat -c '%a' -- "$int_rep_file")" "600" "Bütünlük raporu 600 izinli olmalı"
else
    fail "Bütünlük doğrulama raporu doğrulanamadı"
fi

# Bozuk temel çizgi dosyası testi -> 1
corrupt_base="$TEST_ENV_DIR/bozuk.sha256"
printf 'bu gecerli bir sha256 satiri degil\n' > "$corrupt_base"
corrupt_out="$(run_main --verify "$int_dir" "$corrupt_base" 2>&1)"
corrupt_status=$?
assert_eq "$corrupt_status" "1" "Bozuk temel çizgi dosyasında --verify 1 dönmeli"
if printf '%s\n' "$corrupt_out" | grep -q "bozuk biçimde"; then
    pass "Bozuk temel çizgi dosyası için açıklayıcı hata üretildi"
else
    fail "Bozuk temel çizgi hata mesajı beklenenden farklı"
fi

# Eksik --verify argümanı testi -> 1
ver_miss_out="$(run_main --verify "$int_dir" 2>&1)"
ver_miss_status=$?
assert_eq "$ver_miss_status" "1" "Eksik --verify parametresinde 1 dönmeli"
if printf '%s\n' "$ver_miss_out" | grep -q "temel çizgi dosyası belirtilmelidir"; then
    pass "Eksik --verify parametresi için açıklayıcı hata üretildi"
else
    fail "Eksik --verify hata mesajı beklenenden farklı"
fi

# Okunamayan dosya ile kısmi --baseline -> 2
part_int_dir="$TEST_ENV_DIR/partial_integrity"
mkdir -p "$part_int_dir"
printf 'normal\n' > "$part_int_dir/normal.txt"
printf 'gizli\n' > "$part_int_dir/okunamaz.txt"
chmod 000 "$part_int_dir/okunamaz.txt"
part_base_out="$(run_main --baseline "$part_int_dir" 2>&1)"
part_base_status=$?
assert_eq "$part_base_status" "2" "Okunamayan dosya varken --baseline kısmi (2) dönmeli"
if printf '%s\n' "$part_base_out" | grep -q "kısmi oluşturuldu"; then
    pass "Kısmi temel çizgi durumu kullanıcıya açıkça bildirildi"
else
    fail "Kısmi temel çizgi uyarısı gösterilmedi"
fi

# 11. Güvenli izin düzeltme (--fix) testleri
fix_dir="$TEST_ENV_DIR/fix_target"
fix_outside="$TEST_ENV_DIR/fix_outside"
mkdir -p "$fix_dir" "$fix_outside"
printf 'acik metin\n' > "$fix_dir/acik dosya.txt"
printf '#!/bin/bash\necho hi\n' > "$fix_dir/acik_betik.sh"
printf 'normal\n' > "$fix_dir/normal.txt"
printf 'disaridaki\n' > "$fix_outside/dis.txt"
chmod 666 "$fix_dir/acik dosya.txt"
chmod 777 "$fix_dir/acik_betik.sh"
chmod 644 "$fix_dir/normal.txt"
chmod 666 "$fix_outside/dis.txt"
ln -s "$fix_outside/dis.txt" "$fix_dir/dis_link.txt"

# Varsayılan önizleme (dry-run) izinleri değiştirmemeli
fix_dry_out="$(run_main --fix "$fix_dir" 2>&1)"
fix_dry_rc=$?
assert_eq "$fix_dry_rc" "0" "--fix varsayılan önizleme 0 dönmeli"
if printf '%s\n' "$fix_dry_out" | grep -q "Değiştirilecek öğeler: 2" \
    && printf '%s\n' "$fix_dry_out" | grep -q "Önizleme tamamlandı"; then
    pass "--fix önizlemesi 2 herkese yazılabilir dosyayı listeledi"
else
    fail "--fix önizleme çıktısı beklenenden farklı"
fi
assert_eq "$(stat -c '%a' -- "$fix_dir/acik dosya.txt")" "666" "--fix dry-run dosya iznini değiştirmemeli"

# --apply ile düzeltme
fix_apply_out="$(run_main --fix "$fix_dir" --apply 2>&1)"
fix_apply_rc=$?
assert_eq "$fix_apply_rc" "0" "--fix --apply 0 dönmeli"
assert_eq "$(stat -c '%a' -- "$fix_dir/acik dosya.txt")" "664" "--fix --apply 666 -> 664 yapmalı"
assert_eq "$(stat -c '%a' -- "$fix_dir/acik_betik.sh")" "775" "--fix --apply 777 -> 775 yapmalı"
assert_eq "$(stat -c '%a' -- "$fix_dir/normal.txt")" "644" "--fix --apply normal dosyaya dokunmamalı"
assert_eq "$(stat -c '%a' -- "$fix_outside/dis.txt")" "666" "--fix symlink hedefindeki dış dosyaya dokunmamalı"

fix_rep_line="$(printf '%s\n' "$fix_apply_out" | grep '^Rapor kaydedildi: ' || true)"
fix_rep_file="${fix_rep_line#Rapor kaydedildi: }"
if [[ -n "$fix_rep_file" && -f "$fix_rep_file" ]] \
    && grep -q "DEĞİŞTİRİLEN ÖĞELER (2)" "$fix_rep_file"; then
    pass "--fix işlem raporu doğru içerikle oluşturuldu"
    assert_eq "$(stat -c '%a' -- "$fix_rep_file")" "600" "İzin işlem raporu 600 izinli olmalı"
else
    fail "--fix işlem raporu doğrulanamadı"
fi

# 12. Güvenli izin şablonu (--template) testleri
tpl_dir="$TEST_ENV_DIR/template_target"
mkdir -p "$tpl_dir/alt klasor"
printf 'belge\n' > "$tpl_dir/belge.txt"
printf '#!/bin/bash\necho calis\n' > "$tpl_dir/arac"
printf 'not\n' > "$tpl_dir/alt klasor/not.txt"
chmod 666 "$tpl_dir/belge.txt"
chmod 777 "$tpl_dir/arac"
chmod 666 "$tpl_dir/alt klasor/not.txt"

# dry-run izinleri değiştirmemeli
tpl_dry_out="$(run_main --template "$tpl_dir" strict 2>&1)"
tpl_dry_rc=$?
assert_eq "$tpl_dry_rc" "0" "--template strict önizleme 0 dönmeli"
if printf '%s\n' "$tpl_dry_out" | grep -q "Önizleme tamamlandı"; then
    pass "--template varsayılan olarak önizleme kipinde çalıştı"
else
    fail "--template önizleme mesajı görünmedi"
fi
assert_eq "$(stat -c '%a' -- "$tpl_dir/belge.txt")" "666" "--template dry-run dosya iznini değiştirmemeli"

# strict --apply (dizin 700, dosya 600, betik 700)
run_main --template "$tpl_dir" strict --apply >/dev/null 2>&1
assert_eq "$?" "0" "--template strict --apply 0 dönmeli"
assert_eq "$(stat -c '%a' -- "$tpl_dir/alt klasor")" "700" "strict şablonunda dizin 700 olmalı"
assert_eq "$(stat -c '%a' -- "$tpl_dir/belge.txt")" "600" "strict şablonunda normal dosya 600 olmalı"
assert_eq "$(stat -c '%a' -- "$tpl_dir/arac")" "700" "strict şablonunda çalıştırılabilir betik 700 olmalı"

# shared --apply (dizin 750, dosya 640, betik 750)
run_main --template "$tpl_dir" shared --apply >/dev/null 2>&1
assert_eq "$?" "0" "--template shared --apply 0 dönmeli"
assert_eq "$(stat -c '%a' -- "$tpl_dir/alt klasor")" "750" "shared şablonunda dizin 750 olmalı"
assert_eq "$(stat -c '%a' -- "$tpl_dir/belge.txt")" "640" "shared şablonunda normal dosya 640 olmalı"
assert_eq "$(stat -c '%a' -- "$tpl_dir/arac")" "750" "shared şablonunda çalıştırılabilir betik 750 olmalı"

# standard --apply (dizin 755, dosya 644, betik 755)
run_main --template "$tpl_dir" standard --apply >/dev/null 2>&1
assert_eq "$?" "0" "--template standard --apply 0 dönmeli"
assert_eq "$(stat -c '%a' -- "$tpl_dir/alt klasor")" "755" "standard şablonunda dizin 755 olmalı"
assert_eq "$(stat -c '%a' -- "$tpl_dir/belge.txt")" "644" "standard şablonunda normal dosya 644 olmalı"
assert_eq "$(stat -c '%a' -- "$tpl_dir/arac")" "755" "standard şablonunda çalıştırılabilir betik 755 olmalı"

# 13. Güvenlik engeli ve geçersiz parametre testleri (--fix / --template)
sys_fix_out="$(run_main --fix /etc 2>&1)"
assert_eq "$?" "1" "Kritik sistem dizininde (--fix /etc) 1 dönmeli"
if printf '%s\n' "$sys_fix_out" | grep -q "kritik sistem dizininde izin değişikliği engellendi"; then
    pass "Kritik sistem dizini güvenlik engeli doğrulandı"
else
    fail "Sistem dizini güvenlik engeli mesajı beklenenden farklı"
fi

bad_tpl_out="$(run_main --template "$tpl_dir" gecersiz 2>&1)"
assert_eq "$?" "1" "Geçersiz şablon adında 1 dönmeli"
if printf '%s\n' "$bad_tpl_out" | grep -q "Geçersiz izin şablonu"; then
    pass "Geçersiz şablon adı için açıklayıcı hata üretildi"
else
    fail "Geçersiz şablon hata mesajı beklenenden farklı"
fi

bad_mode_out="$(run_main --fix "$fix_dir" --yanlis 2>&1)"
assert_eq "$?" "1" "Geçersiz --fix kipinde 1 dönmeli"
if printf '%s\n' "$bad_mode_out" | grep -q "Geçersiz kip parametresi"; then
    pass "Geçersiz kip parametresi için açıklayıcı hata üretildi"
else
    fail "Geçersiz kip hata mesajı beklenenden farklı"
fi

# 14. TUI ve GUI bağımlılık / argüman kontrolleri ve izole uçtan uca akış testleri
tui_notty_out="$(run_main --tui </dev/null 2>&1)"
assert_eq "$?" "1" "TTY olmayan ortamda --tui 1 dönmeli"
if printf '%s\n' "$tui_notty_out" | grep -q "etkileşimli terminal (TTY)"; then
    pass "--tui TTY eksikliği uyarısı doğrulandı"
else
    fail "--tui TTY eksikliği mesajı beklenenden farklı"
fi

tui_extra_out="$(run_main --tui fazladan 2>&1)"
assert_eq "$?" "1" "--tui ek argüman aldığında 1 dönmeli"
if printf '%s\n' "$tui_extra_out" | grep -q "ek argüman kabul etmez"; then
    pass "--tui ek argüman reddi doğrulandı"
else
    fail "--tui ek argüman hata mesajı beklenenden farklı"
fi

gui_nodisp_out="$(DISPLAY="" WAYLAND_DISPLAY="" run_main --gui 2>&1)"
assert_eq "$?" "1" "Grafik oturumu yokken --gui 1 dönmeli"
if printf '%s\n' "$gui_nodisp_out" | grep -q "Grafik oturumu"; then
    pass "--gui DISPLAY/WAYLAND_DISPLAY eksikliği uyarısı doğrulandı"
else
    fail "--gui grafik oturumu mesajı beklenenden farklı"
fi

gui_extra_out="$(run_main --gui fazladan 2>&1)"
assert_eq "$?" "1" "--gui ek argüman aldığında 1 dönmeli"
if printf '%s\n' "$gui_extra_out" | grep -q "ek argüman kabul etmez"; then
    pass "--gui ek argüman reddi doğrulandı"
else
    fail "--gui ek argüman hata mesajı beklenenden farklı"
fi

# Sahte (mock) whiptail ile uçtan uca TUI tarama testi
mock_bin="$TEST_ENV_DIR/mock_bin"
mkdir -p "$mock_bin"
tui_state_file="$TEST_ENV_DIR/tui_step"
tui_rep_dir="$TEST_ENV_DIR/tui_reports"
printf '0\n' > "$tui_state_file"

cat > "$mock_bin/whiptail" <<EOF
#!/bin/bash
step="\$(cat "$tui_state_file")"
step=\$((step + 1))
printf '%s\n' "\$step" > "$tui_state_file"
case "\$step" in
    1) printf '1' >&2 ;;
    2) printf '%s' "$SAMPLE_DIR" >&2 ;;
    3) exit 0 ;;
    *) printf '0' >&2 ;;
esac
EOF
chmod 700 "$mock_bin/whiptail"

PATH="$mock_bin:$PATH" FILEGUARD_FORCE_TUI=1 LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$tui_rep_dir" BASELINE_DIR="$TEST_BASELINE_DIR" \
    "$REPO_ROOT/main.sh" --tui >/dev/null 2>&1
assert_eq "$?" "0" "Mock whiptail ile TUI tarama akışı 0 dönmeli"
tui_rep_count="$(find "$tui_rep_dir" -maxdepth 1 -type f -name 'scan_report_*.txt' 2>/dev/null | wc -l)"
assert_eq "$tui_rep_count" "1" "TUI tarama akışı çekirdek üzerinden 1 tarama raporu üretmeli"

# C yerel ayarında _tui_ensure_utf8_locale UTF-8'e geçmeli
tui_charmap="$(
    LC_ALL=C LANG=C bash -c '
        source "'"$REPO_ROOT"'/interfaces/tui.sh"
        _tui_ensure_utf8_locale
        locale charmap
    ' 2>/dev/null || true
)"
assert_eq "$tui_charmap" "UTF-8" "TUI C/POSIX yerel ayarında otomatik UTF-8'e geçmeli"

# Sahte (mock) zenity ile uçtan uca GUI izin düzeltme (önizleme -> onay -> uygulama) testi
gui_state_file="$TEST_ENV_DIR/gui_step"
gui_rep_dir="$TEST_ENV_DIR/gui_reports"
gui_fix_dir="$TEST_ENV_DIR/gui_fix_target"
mkdir -p "$gui_fix_dir"
printf 'gui acik dosya\n' > "$gui_fix_dir/acik.txt"
chmod 666 "$gui_fix_dir/acik.txt"
printf '0\n' > "$gui_state_file"

cat > "$mock_bin/zenity" <<EOF
#!/bin/bash
step="\$(cat "$gui_state_file")"
step=\$((step + 1))
printf '%s\n' "\$step" > "$gui_state_file"
case "\$step" in
    1) printf 'fix\n' ;;
    2) printf '%s\n' "$gui_fix_dir" ;;
    3) exit 0 ;;
    4) exit 0 ;;
    5) exit 0 ;;
    *) exit 1 ;;
esac
EOF
chmod 700 "$mock_bin/zenity"

PATH="$mock_bin:$PATH" FILEGUARD_FORCE_GUI=1 LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$gui_rep_dir" BASELINE_DIR="$TEST_BASELINE_DIR" \
    "$REPO_ROOT/main.sh" --gui >/dev/null 2>&1
assert_eq "$?" "0" "Mock zenity ile GUI izin düzeltme akışı 0 dönmeli"
assert_eq "$(stat -c '%a' -- "$gui_fix_dir/acik.txt")" "664" "GUI onaylı düzeltme 666 -> 664 uygulamalı"
gui_rep_count="$(find "$gui_rep_dir" -maxdepth 1 -type f -name 'permission_action_*.txt' 2>/dev/null | wc -l)"
assert_eq "$gui_rep_count" "2" "GUI düzeltme akışı önizleme ve uygulama için 2 rapor üretmeli"

# 15. Cron desteği izole testleri (gerçek kullanıcı crontab'ına dokunmadan sahte crontab ile)
fake_crontab_store="$TEST_ENV_DIR/fake_crontab.txt"
printf '0 1 * * * /usr/local/bin/diger_yedek # DIGER-GOREV\n' > "$fake_crontab_store"

cat > "$mock_bin/crontab" <<EOF
#!/bin/bash
if [[ "\${1:-}" == "-l" ]]; then
    if [[ -f "$fake_crontab_store" ]]; then
        cat "$fake_crontab_store"
        exit 0
    fi
    exit 1
elif [[ -n "\${1:-}" && -f "\$1" ]]; then
    cp -- "\$1" "$fake_crontab_store"
    exit 0
fi
exit 1
EOF
chmod 700 "$mock_bin/crontab"

run_cron_main() {
    PATH="$mock_bin:$PATH" LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$TEST_REPORT_DIR" BASELINE_DIR="$TEST_BASELINE_DIR" \
        "$REPO_ROOT/main.sh" "$@"
}

cron_empty_out="$(run_cron_main --cron list 2>&1)"
assert_eq "$?" "0" "Kayıtlı FileGuard görevi yokken --cron list 0 dönmeli"
if printf '%s\n' "$cron_empty_out" | grep -q "bulunamadı"; then
    pass "--cron list boş durumu doğru gösterdi"
else
    fail "--cron list boş durum mesajı beklenenden farklı"
fi

cron_add_out="$(run_cron_main --cron add "$SAMPLE_DIR" daily 2>&1)"
assert_eq "$?" "0" "--cron add daily 0 dönmeli"
if printf '%s\n' "$cron_add_out" | grep -q "Cron görevi hazırlandı" \
    && grep -q "0 3 \* \* \*" "$fake_crontab_store" \
    && grep -q "# PARDUS-FILEGUARD" "$fake_crontab_store"; then
    pass "--cron add daily doğru zamanlama ve etiketle eklendi"
else
    fail "--cron add daily crontab kaydı doğrulanamadı"
fi

# Aynı görevi tekrar eklemek kopya oluşturmamalı
cron_dup_out="$(run_cron_main --cron add "$SAMPLE_DIR" daily 2>&1)"
assert_eq "$?" "0" "Aynı cron görevi tekrar eklendiğinde 0 dönmeli"
dup_count="$(grep -c "# PARDUS-FILEGUARD" "$fake_crontab_store")"
assert_eq "$dup_count" "1" "Aynı cron görevi çiftlenmemeli"
if printf '%s\n' "$cron_dup_out" | grep -q "zaten kayıtlı"; then
    pass "Tekrar eden cron görevi için bilgi mesajı üretildi"
else
    fail "Tekrar eden cron bilgi mesajı görünmedi"
fi

# Özel 5 alanlı cron ifadesi
run_cron_main --cron add "$SAMPLE_DIR" "*/15 * * * *" >/dev/null 2>&1
assert_eq "$?" "0" "Geçerli 5 alanlı özel cron ifadesi kabul edilmeli"
cron_list_out="$(run_cron_main --cron list 2>&1)"
if printf '%s\n' "$cron_list_out" | grep -q "Kayıtlı görev sayısı: 2"; then
    pass "--cron list 2 kayıtlı görevi doğru listeledi"
else
    fail "--cron list beklenen 2 görevi göstermedi"
fi

# Hatalı / enjeksiyon içeren cron ifadesi reddedilmeli
cron_bad_out="$(run_cron_main --cron add "$SAMPLE_DIR" "0 3 * * *; id" 2>&1)"
assert_eq "$?" "1" "Geçersiz cron ifadesinde 1 dönmeli"
if printf '%s\n' "$cron_bad_out" | grep -q "Geçersiz cron zamanlaması"; then
    pass "Geçersiz cron ifadesi güvenlik kontrolüyle reddedildi"
else
    fail "Geçersiz cron ifadesi hata mesajı beklenenden farklı"
fi

# --cron remove yalnızca FileGuard satırlarını kaldırmalı, diğer kullanıcı görevini korumalı
cron_rem_out="$(run_cron_main --cron remove 2>&1)"
assert_eq "$?" "0" "--cron remove 0 dönmeli"
if printf '%s\n' "$cron_rem_out" | grep -q "kaldırıldı (2 adet)" \
    && ! grep -q "# PARDUS-FILEGUARD" "$fake_crontab_store" \
    && grep -q "# DIGER-GOREV" "$fake_crontab_store"; then
    pass "--cron remove yalnızca FileGuard görevlerini kaldırdı, diğer görev korundu"
else
    fail "--cron remove beklenen sonucu vermedi"
fi

# Geçersiz --cron alt komutu
cron_sub_out="$(run_cron_main --cron gecersiz 2>&1)"
assert_eq "$?" "1" "Geçersiz --cron alt komutunda 1 dönmeli"
if printf '%s\n' "$cron_sub_out" | grep -q "Geçersiz veya eksik --cron alt komutu"; then
    pass "Geçersiz --cron alt komutu doğrulandı"
else
    fail "Geçersiz --cron alt komutu mesajı beklenenden farklı"
fi

# 16. SUID/SGID tespiti, --chown, --check ve --version testleri
suid_dir="$TEST_ENV_DIR/suid_case"
mkdir -p "$suid_dir"
printf 'normal\n' > "$suid_dir/normal.txt"
printf 'sgid dosya\n' > "$suid_dir/sgid_dosya"
chmod 2755 "$suid_dir/sgid_dosya"

suid_out="$(run_main --scan "$suid_dir" 2>&1)"
assert_eq "$?" "0" "SUID/SGID içeren dizin taraması 0 dönmeli"
if printf '%s\n' "$suid_out" | grep -q "SUID/SGID bitli dosyalar: 1" \
    && printf '%s\n' "$suid_out" | grep -q "sgid_dosya"; then
    pass "SGID bitli dosya tek geçişli taramada doğru tespit edildi"
else
    fail "SUID/SGID dosyası tespit edilemedi"
fi

# --chown dry-run ve doğrulama testleri
chown_dir="$TEST_ENV_DIR/chown_case"
mkdir -p "$chown_dir"
printf 'veri\n' > "$chown_dir/dosya.txt"
cur_user="$(id -un)"
cur_group="$(id -gn)"

chown_same_out="$(run_main --chown "$chown_dir" "${cur_user}:${cur_group}" 2>&1)"
assert_eq "$?" "0" "Mevcut sahip ile --chown dry-run 0 dönmeli"
if printf '%s\n' "$chown_same_out" | grep -q "Değiştirilecek öğeler: 0"; then
    pass "--chown zaten aynı sahiplikte olan öğeleri atladı"
else
    fail "--chown aynı sahiplikte beklenmeyen değişiklik gösterdi"
fi

chown_root_dry="$(run_main --chown "$chown_dir" "root" 2>&1)"
assert_eq "$?" "0" "Geçerli kullanıcıya (root) --chown dry-run 0 dönmeli"
if printf '%s\n' "$chown_root_dry" | grep -q "Değiştirilecek öğeler: 2" \
    && printf '%s\n' "$chown_root_dry" | grep -q "Önizleme tamamlandı"; then
    pass "--chown dry-run değiştirilecek öğeleri değişiklik yapmadan listeledi"
else
    fail "--chown dry-run önizleme çıktısı beklenenden farklı"
fi

chown_bad_user="$(run_main --chown "$chown_dir" "olmayan_kullanici_xyz_99" 2>&1)"
assert_eq "$?" "1" "Olmayan kullanıcı ile --chown 1 dönmeli"
if printf '%s\n' "$chown_bad_user" | grep -q "kullanıcı bulunamadı"; then
    pass "--chown olmayan kullanıcıyı doğru reddetti"
else
    fail "--chown olmayan kullanıcı mesajı beklenenden farklı"
fi

chown_sys_out="$(run_main --chown /etc "$cur_user" 2>&1)"
assert_eq "$?" "1" "Kritik sistem dizininde (--chown /etc) 1 dönmeli"
if printf '%s\n' "$chown_sys_out" | grep -q "kritik sistem dizininde izin değişikliği engellendi"; then
    pass "--chown kritik sistem dizini koruması doğrulandı"
else
    fail "--chown sistem dizini koruması çalışmadı"
fi

# --version ve --check testleri
ver_out="$(run_main --version 2>&1)"
assert_eq "$?" "0" "--version 0 dönmeli"
if printf '%s\n' "$ver_out" | grep -q "Pardus FileGuard 1.0.0"; then
    pass "--version sürüm bilgisini doğru gösterdi"
else
    fail "--version çıktısı beklenenden farklı"
fi

ver_extra_out="$(run_main --version fazladan 2>&1)"
assert_eq "$?" "1" "--version ek argüman aldığında 1 dönmeli"
if printf '%s\n' "$ver_extra_out" | grep -q "ek argüman kabul etmez"; then
    pass "--version ek argüman reddi doğrulandı"
else
    fail "--version ek argüman mesajı beklenenden farklı"
fi

chk_out="$(run_main --check 2>&1)"
assert_eq "$?" "0" "--check 0 dönmeli"
if printf '%s\n' "$chk_out" | grep -q "Tüm zorunlu araçlar hazır"; then
    pass "--check tüm zorunlu çekirdek araçlarını doğruladı"
else
    fail "--check çıktısı beklenenden farklı"
fi

# 17. TUI gezgin (TREE + SELECT) ve demo klasör betiği testi
tui_tree_state="$TEST_ENV_DIR/tui_tree_step"
tui_tree_rep_dir="$TEST_ENV_DIR/tui_tree_reports"
printf '0\n' > "$tui_tree_state"

cat > "$mock_bin/whiptail" <<EOF
#!/bin/bash
step="\$(cat "$tui_tree_state")"
step=\$((step + 1))
printf '%s\n' "\$step" > "$tui_tree_state"
case "\$step" in
    1) printf '1' >&2 ;;
    2) printf 'TREE' >&2 ;;
    3) exit 0 ;;
    4) printf 'SELECT' >&2 ;;
    5) exit 0 ;;
    *) printf '0' >&2 ;;
esac
EOF
chmod 700 "$mock_bin/whiptail"

(
    cd "$SAMPLE_DIR" || exit 1
    PATH="$mock_bin:$PATH" FILEGUARD_FORCE_TUI=1 LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$tui_tree_rep_dir" BASELINE_DIR="$TEST_BASELINE_DIR" \
        "$REPO_ROOT/main.sh" --tui >/dev/null 2>&1
)
assert_eq "$?" "0" "TUI klasör gezgini (TREE + SELECT) akışı 0 dönmeli"
tui_tree_rep_count="$(find "$tui_tree_rep_dir" -maxdepth 1 -type f -name 'scan_report_*.txt' 2>/dev/null | wc -l)"
assert_eq "$tui_tree_rep_count" "1" "TUI gezgini üzerinden seçilen dizin için 1 tarama raporu üretilmeli"

printf '\n=== TEST ÖZETİ: %d başarılı, %d başarısız (toplam %d) ===\n' \
    "$PASS_COUNT" "$FAIL_COUNT" "$((PASS_COUNT + FAIL_COUNT))"
[[ "$FAIL_COUNT" -eq 0 ]]
