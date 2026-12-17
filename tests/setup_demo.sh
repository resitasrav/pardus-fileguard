#!/bin/bash

# Pardus FileGuard
# Adım adım deneme yapmak için kolayca sıfırlanabilen / silinebilen demo klasörü oluşturur.

set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DEMO_DIR="$SCRIPT_DIR/demo_playground"

show_demo_tree() {
    local root="$1"
    local path
    local rel
    local depth
    local indent
    local perm
    local kind

    printf 'Demo klasörü: %s\n' "$root"
    printf '%s\n' "===================================================="

    while IFS= read -r -d '' path; do
        if [[ "$path" == "$root" ]]; then
            perm="$(stat -c '%a' -- "$path" 2>/dev/null || printf '???')"
            printf '[d %4s] demo_playground/\n' "$perm"
            continue
        fi

        rel="${path#"$root"/}"
        depth="${rel//[^\/]/}"
        indent=""
        local i
        for ((i = 0; i <= ${#depth}; i++)); do
            indent+="  "
        done

        perm="$(stat -c '%a' -- "$path" 2>/dev/null || printf '???')"
        if [[ -d "$path" ]]; then
            kind="d"
            printf '%s[%s %4s] %s/\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
        else
            kind="f"
            printf '%s[%s %4s] %s\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
        fi
    done < <(find "$root" -maxdepth 4 \( -type d -o -type f \) -print0 | LC_ALL=C sort -z)
}

case "${1:-}" in
    --clean)
        if [[ -d "$DEMO_DIR" ]]; then
            chmod -R u+rwx "$DEMO_DIR" 2>/dev/null || true
            rm -rf -- "$DEMO_DIR"
            printf 'Demo klasörü silindi: %s\n' "$DEMO_DIR"
        else
            printf 'Demo klasörü zaten mevcut değil: %s\n' "$DEMO_DIR"
        fi
        exit 0
        ;;
    --tree)
        if [[ ! -d "$DEMO_DIR" ]]; then
            printf 'Demo klasörü yok. Önce ./tests/setup_demo.sh çalıştırın.\n' >&2
            exit 1
        fi
        show_demo_tree "$DEMO_DIR"
        exit 0
        ;;
    "")
        ;;
    *)
        printf 'Kullanım: ./tests/setup_demo.sh [--tree|--clean]\n' >&2
        exit 1
        ;;
esac

# Önce eski demo klasörünü temizleyip sıfırdan oluştur
if [[ -d "$DEMO_DIR" ]]; then
    chmod -R u+rwx "$DEMO_DIR" 2>/dev/null || true
    rm -rf -- "$DEMO_DIR"
fi

mkdir -p \
    "$DEMO_DIR/01_normal_dosyalar" \
    "$DEMO_DIR/02_riskli_izinler" \
    "$DEMO_DIR/03_betikler" \
    "$DEMO_DIR/04_sablon_deneme/alt_klasor" \
    "$DEMO_DIR/05_butunluk_testi"

chmod 755 \
    "$DEMO_DIR" \
    "$DEMO_DIR/01_normal_dosyalar" \
    "$DEMO_DIR/02_riskli_izinler" \
    "$DEMO_DIR/03_betikler" \
    "$DEMO_DIR/04_sablon_deneme" \
    "$DEMO_DIR/04_sablon_deneme/alt_klasor" \
    "$DEMO_DIR/05_butunluk_testi"

# 01: Normal güvenli dosya
printf 'Bu normal izinli (644) güvenli bir örnek dosyadır.\n' > "$DEMO_DIR/01_normal_dosyalar/belge.txt"
chmod 644 "$DEMO_DIR/01_normal_dosyalar/belge.txt"

# 02: Herkese yazılabilir ve SGID riskli dosyalar
printf 'Herkese yazılabilir (666) örnek dosya — --scan ve --fix testi için.\n' > "$DEMO_DIR/02_riskli_izinler/herkese_acik.txt"
printf 'Boşluklu isimli herkese yazılabilir (666) dosya.\n' > "$DEMO_DIR/02_riskli_izinler/bosluklu acik dosya.txt"
printf 'SGID bitli (2755) örnek dosya — SUID/SGID tarama testi için.\n' > "$DEMO_DIR/02_riskli_izinler/sgid_ornek"
chmod 666 "$DEMO_DIR/02_riskli_izinler/herkese_acik.txt"
chmod 666 "$DEMO_DIR/02_riskli_izinler/bosluklu acik dosya.txt"
chmod 2755 "$DEMO_DIR/02_riskli_izinler/sgid_ornek"

# 03: Çalıştırılabilir ve pasif betikler
printf '#!/bin/bash\necho "Çalıştırılabilir kabuk betiği"\n' > "$DEMO_DIR/03_betikler/calisan_betik.sh"
printf '#!/usr/bin/env bash\necho "Uzantısız ama shebang içeren betik"\n' > "$DEMO_DIR/03_betikler/uzantisiz_arac"
printf '#!/bin/bash\necho "Yürütme izni olmayan pasif betik"\n' > "$DEMO_DIR/03_betikler/pasif_betik.sh"
chmod 755 "$DEMO_DIR/03_betikler/calisan_betik.sh"
chmod 755 "$DEMO_DIR/03_betikler/uzantisiz_arac"
chmod 644 "$DEMO_DIR/03_betikler/pasif_betik.sh"

# 04: İzin şablonu (--template) denemesi için karışık izinli klasör
printf 'Şablon testi için not dosyası (başlangıç: 666).\n' > "$DEMO_DIR/04_sablon_deneme/alt_klasor/not.txt"
printf '#!/bin/bash\necho "Şablon testi betiği (başlangıç: 777)"\n' > "$DEMO_DIR/04_sablon_deneme/uygulama.sh"
chmod 666 "$DEMO_DIR/04_sablon_deneme/alt_klasor/not.txt"
chmod 777 "$DEMO_DIR/04_sablon_deneme/uygulama.sh"

# 05: SHA-256 bütünlük (--baseline / --verify) denemesi
printf 'Değişiklik izlenecek örnek rapor taslağı.\n' > "$DEMO_DIR/05_butunluk_testi/rapor_taslagi.txt"
printf 'MOD=guvenli\n' > "$DEMO_DIR/05_butunluk_testi/ayarlar.conf"
chmod 644 "$DEMO_DIR/05_butunluk_testi/rapor_taslagi.txt"
chmod 644 "$DEMO_DIR/05_butunluk_testi/ayarlar.conf"

show_demo_tree "$DEMO_DIR"
printf '\nDemo klasörü hazır! Sıfırlamak için: ./tests/setup_demo.sh | Silmek için: ./tests/setup_demo.sh --clean\n'
