#!/bin/bash

# Pardus FileGuard
# İzole ve güvenli izin denetimi test betiği

set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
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
    LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$TEST_REPORT_DIR" "$PROJECT_ROOT/main.sh" "$@"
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
LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$burst_report_dir" "$PROJECT_ROOT/main.sh" --scan "$SAMPLE_DIR" >/dev/null 2>&1
LOG_DIR="$TEST_LOG_DIR" REPORT_DIR="$burst_report_dir" "$PROJECT_ROOT/main.sh" --scan "$SAMPLE_DIR" >/dev/null 2>&1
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
    source "$PROJECT_ROOT/core/permissions.sh"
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
    source "$PROJECT_ROOT/core/logger.sh"
    LOG_DIR="$dyn_log_dir"
    log_info "Dinamik log dizini testi"
) && [[ -s "$dyn_log_dir/fileguard.log" ]]; then
    pass "LOG_DIR sonradan değiştirildiğinde yeni dizine doğru log yazıldı"
else
    fail "Dinamik LOG_DIR değişimi çalışmadı"
fi

printf '\n=== TEST ÖZETİ: %d başarılı, %d başarısız (toplam %d) ===\n' \
    "$PASS_COUNT" "$FAIL_COUNT" "$((PASS_COUNT + FAIL_COUNT))"
[[ "$FAIL_COUNT" -eq 0 ]]
