#!/bin/bash

# Pardus FileGuard
# Dosya izinleri analiz modülü (yalnızca okuma amaçlı)

# Tarama dönüş kodları
SCAN_EXIT_OK=0
SCAN_EXIT_ERROR=1
SCAN_EXIT_PARTIAL=2

# Tarama sonuçlarını tutan diziler (CLI, TUI ve GUI tarafından ortak kullanılır)
WORLD_WRITABLE_FILES=()
UNOWNED_FILES=()
EXECUTABLE_SCRIPTS=()
SCAN_ACCESS_ERRORS=()
SCAN_STATUS="idle"

# Çalıştırılabilir betik uzantıları (config/settings.conf ile özelleştirilebilir)
: "${SCRIPT_EXTENSIONS:=sh bash zsh ksh dash py pl rb awk php}"

# Kesinti durumunda temizlenecek geçici dosyalar
_PERM_TEMP_FILES=()

# Log modülü yüklüyse kayıt yazar.
_perm_log() {
    local level="$1"
    local message="$2"

    if declare -F log_message >/dev/null 2>&1; then
        log_message "$level" "$message"
    fi
}

# Aktif geçici dosyaları güvenli şekilde temizler.
cleanup_permission_temp_files() {
    local tmp_file

    for tmp_file in "${_PERM_TEMP_FILES[@]}"; do
        if [[ -n "$tmp_file" && -f "$tmp_file" ]]; then
            rm -f -- "$tmp_file"
        fi
    done
    _PERM_TEMP_FILES=()
}

# Geçici dosya oluşturur ve başarısızlık durumunu kontrol eder.
_create_temp_file() {
    local tmp_file

    if ! tmp_file="$(umask 077 && mktemp 2>/dev/null)"; then
        printf 'HATA: Geçici dosya oluşturulamadı.\n' >&2
        _perm_log "ERROR" "Geçici dosya oluşturulamadı."
        return 1
    fi

    _PERM_TEMP_FILES+=("$tmp_file")
    printf '%s' "$tmp_file"
    return 0
}

# Tek bir geçici dosyayı siler ve takip listesinden çıkarır.
_remove_temp_file() {
    local target="$1"
    local remaining=()
    local item

    if [[ -n "$target" && -f "$target" ]]; then
        rm -f -- "$target"
    fi

    for item in "${_PERM_TEMP_FILES[@]}"; do
        if [[ "$item" != "$target" ]]; then
            remaining+=("$item")
        fi
    done
    _PERM_TEMP_FILES=("${remaining[@]}")
}

# Erişim veya tarama hatalarını tekrar etmeden kaydeder ve uyarı üretir.
_record_access_error() {
    local err_msg="$1"
    local existing

    for existing in "${SCAN_ACCESS_ERRORS[@]}"; do
        if [[ "$existing" == "$err_msg" ]]; then
            return 0
        fi
    done

    SCAN_ACCESS_ERRORS+=("$err_msg")
    printf 'UYARI: %s\n' "$err_msg" >&2
    _perm_log "WARN" "$err_msg"
}

# find komutunun stderr çıktısındaki hataları sınıflandırarak işler.
# Çıktı: Erişim hatası varsa 2, başka hata varsa 1, hata yoksa 0 döner.
_process_find_errors() {
    local err_file="$1"
    local find_rc="$2"
    local line
    local cleaned
    local had_access_err=0
    local had_other_err=0

    if [[ -s "$err_file" ]]; then
        while IFS= read -r line; do
            [[ -z "$line" ]] && continue
            cleaned="${line#find: }"
            if LC_ALL=C printf '%s\n' "$cleaned" | grep -Eiq 'permission denied|erişim engellendi'; then
                _record_access_error "Erişim izni hatası: $cleaned"
                had_access_err=1
            else
                _record_access_error "Tarama hatası: $cleaned"
                had_other_err=1
            fi
        done < "$err_file"
    fi

    if [[ "$find_rc" -ne 0 ]]; then
        if [[ "$had_other_err" -eq 1 ]]; then
            return "$SCAN_EXIT_ERROR"
        fi
        if [[ "$had_access_err" -eq 1 ]]; then
            return "$SCAN_EXIT_PARTIAL"
        fi
        _record_access_error "find komutu beklenmeyen hata koduyla sonlandı (kod: $find_rc)"
        return "$SCAN_EXIT_ERROR"
    fi

    if [[ "$had_access_err" -eq 1 ]]; then
        return "$SCAN_EXIT_PARTIAL"
    fi

    return "$SCAN_EXIT_OK"
}

# Taranacak dizinin varlığını ve erişilebilirliğini kontrol eder.
validate_target_dir() {
    local target_dir="${1:-}"

    if [[ -z "$target_dir" ]]; then
        printf 'HATA: Taranacak dizin belirtilmedi.\n' >&2
        _perm_log "ERROR" "Taranacak dizin belirtilmedi."
        return 1
    fi

    if [[ -L "$target_dir" && ! -e "$target_dir" ]]; then
        printf 'HATA: Bozuk veya döngüsel sembolik bağlantı: %s\n' "$target_dir" >&2
        _perm_log "ERROR" "Bozuk veya döngüsel sembolik bağlantı: $target_dir"
        return 1
    fi

    if [[ ! -e "$target_dir" ]]; then
        printf 'HATA: Dizin bulunamadı: %s\n' "$target_dir" >&2
        _perm_log "ERROR" "Dizin bulunamadı: $target_dir"
        return 1
    fi

    if [[ ! -d "$target_dir" ]]; then
        printf 'HATA: Belirtilen yol bir dizin değil: %s\n' "$target_dir" >&2
        _perm_log "ERROR" "Belirtilen yol bir dizin değil: $target_dir"
        return 1
    fi

    if [[ ! -r "$target_dir" || ! -x "$target_dir" ]]; then
        printf 'HATA: Dizine erişim izni yok: %s\n' "$target_dir" >&2
        _perm_log "ERROR" "Dizine erişim izni yok: $target_dir"
        return 1
    fi

    return 0
}

# find komutu için tire (-) ile başlayan göreli yolları güvenli hale getirir.
_safe_find_path() {
    local path="$1"

    if [[ "$path" == -* ]]; then
        printf './%s' "$path"
    else
        printf '%s' "$path"
    fi
}

# Bir dosyanın çalıştırılabilir bir betik olup olmadığını kontrol eder.
# Yalnızca .sh uzantısına güvenmez; yürütme izni, shebang (#!) ve metin kontrolü yapar.
is_executable_script() {
    local file_path="${1:-}"
    local perms
    local ext

    [[ -f "$file_path" ]] || return 1

    # Sembolik bağlantılarda hedef dosyanın gerçek izinlerini okumak için -L kullanılır
    perms="$(stat -L -c '%A' -- "$file_path" 2>/dev/null)" || {
        _record_access_error "Dosya izin bilgisi alınamadı: $file_path"
        return 1
    }

    # Kullanıcı, grup veya diğerleri için en az bir yürütme biti olmalı
    if [[ "${perms:1}" != *[xst]* ]]; then
        return 1
    fi

    # İçeriği inceleyebilmek için okuma izni kontrolü
    if [[ ! -r "$file_path" ]]; then
        _record_access_error "Dosya okunamadı (erişim izni yok): $file_path"
        return 1
    fi

    # 1. Ölçüt: Shebang (#!) başlığı (uzantıdan bağımsız, LC_ALL=C ile yerel ayar güvenli)
    if head -c 128 -- "$file_path" 2>/dev/null | LC_ALL=C tr '\0' '\n' | head -n 1 | LC_ALL=C grep -Eq '^#![[:space:]]*/'; then
        return 0
    fi

    # 2. Ölçüt: Bilinen betik uzantısı (büyük/küçük harf duyarsız) ve ikili olmayan dosya
    if [[ "$file_path" == *.* ]]; then
        ext="$(printf '%s' "${file_path##*.}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
        if [[ " $SCRIPT_EXTENSIONS " == *" $ext "* ]]; then
            if [[ ! -s "$file_path" ]] || LC_ALL=C grep -Iq '' -- "$file_path" 2>/dev/null; then
                return 0
            fi
        fi
    fi

    return 1
}

# Tekil tarama fonksiyonları için ortak find çalıştırıcısı.
# -H: yalnızca başlangıç hedef dizini sembolik bağlantıysa takip eder;
# ağaç içindeki sembolik bağlantıları takip etmez (döngü ve kaçış koruması).
_run_single_filter_find() {
    local target_dir="$1"
    local result_var="$2"
    shift 2

    local search_dir
    local out_file
    local err_file
    local find_rc=0
    local err_rc=0
    local file_path
    local -n result_ref="$result_var"

    validate_target_dir "$target_dir" || return "$SCAN_EXIT_ERROR"

    result_ref=()
    SCAN_ACCESS_ERRORS=()
    search_dir="$(_safe_find_path "$target_dir")"

    out_file="$(_create_temp_file)" || return "$SCAN_EXIT_ERROR"
    err_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        return "$SCAN_EXIT_ERROR"
    }

    find -H "$search_dir" "$@" -print0 >"$out_file" 2>"$err_file" || find_rc=$?

    while IFS= read -r -d '' file_path; do
        result_ref+=("$file_path")
    done < "$out_file"

    _process_find_errors "$err_file" "$find_rc" || err_rc=$?

    _remove_temp_file "$out_file"
    _remove_temp_file "$err_file"
    return "$err_rc"
}

# Herkese yazılabilir normal dosyaları tespit eder.
scan_world_writable() {
    local target_dir="${1:-}"
    _run_single_filter_find "$target_dir" WORLD_WRITABLE_FILES -type f -perm -0002
}

# Geçerli bir kullanıcıya veya gruba sahip olmayan normal dosyaları tespit eder.
scan_unowned_files() {
    local target_dir="${1:-}"
    _run_single_filter_find "$target_dir" UNOWNED_FILES -type f \( -nouser -o -nogroup \)
}

# Çalıştırma iznine sahip betikleri tespit eder.
scan_executable_scripts() {
    local target_dir="${1:-}"
    local candidates=()
    local scan_rc=0
    local file_path

    EXECUTABLE_SCRIPTS=()
    _run_single_filter_find "$target_dir" candidates -type f -perm /111 || scan_rc=$?
    if [[ "$scan_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        return "$SCAN_EXIT_ERROR"
    fi

    for file_path in "${candidates[@]}"; do
        if is_executable_script "$file_path"; then
            EXECUTABLE_SCRIPTS+=("$file_path")
        fi
    done

    if [[ "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 ]]; then
        return "$SCAN_EXIT_PARTIAL"
    fi

    return "$scan_rc"
}

# Tüm izin kontrollerini tek bir find geçişinde çalıştırır.
# Dönüş kodları: 0 = tam tarama, 2 = kısmi tarama (erişim engeli), 1 = başarısız.
run_permission_scan() {
    local target_dir="${1:-}"
    local search_dir
    local out_file
    local err_file
    local find_rc=0
    local status_rc=0
    local record
    local tag
    local file_path

    WORLD_WRITABLE_FILES=()
    UNOWNED_FILES=()
    EXECUTABLE_SCRIPTS=()
    SCAN_ACCESS_ERRORS=()
    SCAN_STATUS="error"

    validate_target_dir "$target_dir" || return "$SCAN_EXIT_ERROR"

    _perm_log "INFO" "Tarama başlatıldı: $target_dir"

    search_dir="$(_safe_find_path "$target_dir")"
    out_file="$(_create_temp_file)" || return "$SCAN_EXIT_ERROR"
    err_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        return "$SCAN_EXIT_ERROR"
    }

    # Tek geçişte herkese yazılabilir (W), sahipsiz (U) ve yürütülebilir (X) dosyaları topla
    find -H "$search_dir" -type f \
        \( -perm -0002 -printf 'W\t%p\0' , \
           \( -nouser -o -nogroup \) -printf 'U\t%p\0' , \
           -perm /111 -printf 'X\t%p\0' \) \
        >"$out_file" 2>"$err_file" || find_rc=$?

    while IFS= read -r -d '' record; do
        tag="${record%%$'\t'*}"
        file_path="${record#*$'\t'}"
        case "$tag" in
            W)
                WORLD_WRITABLE_FILES+=("$file_path")
                ;;
            U)
                UNOWNED_FILES+=("$file_path")
                ;;
            X)
                if is_executable_script "$file_path"; then
                    EXECUTABLE_SCRIPTS+=("$file_path")
                fi
                ;;
        esac
    done < "$out_file"

    _process_find_errors "$err_file" "$find_rc" || status_rc=$?

    _remove_temp_file "$out_file"
    _remove_temp_file "$err_file"

    if [[ "$status_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        SCAN_STATUS="error"
        _perm_log "ERROR" "Tarama başarısız oldu: $target_dir (durum=$SCAN_STATUS, hata=${#SCAN_ACCESS_ERRORS[@]})"
        return "$SCAN_EXIT_ERROR"
    fi

    if [[ "$status_rc" -eq "$SCAN_EXIT_PARTIAL" || "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 ]]; then
        SCAN_STATUS="partial"
        _perm_log "WARN" "Tarama kısmi tamamlandı: $target_dir (durum=$SCAN_STATUS, yazılabilir=${#WORLD_WRITABLE_FILES[@]}, sahipsiz=${#UNOWNED_FILES[@]}, betik=${#EXECUTABLE_SCRIPTS[@]}, hata=${#SCAN_ACCESS_ERRORS[@]})"
        return "$SCAN_EXIT_PARTIAL"
    fi

    SCAN_STATUS="ok"
    _perm_log "INFO" "Tarama tamamlandı: $target_dir (durum=$SCAN_STATUS, yazılabilir=${#WORLD_WRITABLE_FILES[@]}, sahipsiz=${#UNOWNED_FILES[@]}, betik=${#EXECUTABLE_SCRIPTS[@]}, hata=0)"
    return "$SCAN_EXIT_OK"
}
