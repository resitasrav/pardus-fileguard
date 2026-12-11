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
SUID_SGID_FILES=()
SCAN_ACCESS_ERRORS=()
SCAN_STATUS="idle"

# İzin düzeltme ve şablon uygulama sonuçları (CLI, TUI ve GUI ortak)
PERM_CHANGED_ITEMS=()
PERM_FAILED_ITEMS=()
PERM_SKIPPED_COUNT=0
PERM_ACTION_STATUS="idle"

# Çalıştırılabilir betik uzantıları (config/settings.conf ile özelleştirilebilir)
: "${SCRIPT_EXTENSIONS:=sh bash zsh ksh dash py pl rb awk php}"
: "${DEFAULT_TEMPLATE:=standard}"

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

# SUID veya SGID bitine sahip normal dosyaları tespit eder.
scan_suid_sgid() {
    local target_dir="${1:-}"
    _run_single_filter_find "$target_dir" SUID_SGID_FILES -type f -perm /6000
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
    SUID_SGID_FILES=()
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

    # Tek geçişte herkese yazılabilir (W), sahipsiz (U), yürütülebilir (X) ve SUID/SGID (S) dosyaları topla
    find -H "$search_dir" -type f \
        \( -perm -0002 -printf 'W\t%p\0' , \
           \( -nouser -o -nogroup \) -printf 'U\t%p\0' , \
           -perm /111 -printf 'X\t%p\0' , \
           -perm /6000 -printf 'S\t%p\0' \) \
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
            S)
                SUID_SGID_FILES+=("$file_path")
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
        _perm_log "WARN" "Tarama kısmi tamamlandı: $target_dir (durum=$SCAN_STATUS, yazılabilir=${#WORLD_WRITABLE_FILES[@]}, sahipsiz=${#UNOWNED_FILES[@]}, betik=${#EXECUTABLE_SCRIPTS[@]}, suid_sgid=${#SUID_SGID_FILES[@]}, hata=${#SCAN_ACCESS_ERRORS[@]})"
        return "$SCAN_EXIT_PARTIAL"
    fi

    SCAN_STATUS="ok"
    _perm_log "INFO" "Tarama tamamlandı: $target_dir (durum=$SCAN_STATUS, yazılabilir=${#WORLD_WRITABLE_FILES[@]}, sahipsiz=${#UNOWNED_FILES[@]}, betik=${#EXECUTABLE_SCRIPTS[@]}, suid_sgid=${#SUID_SGID_FILES[@]}, hata=0)"
    return "$SCAN_EXIT_OK"
}

# Kritik sistem dizinlerinde izin değişikliği yapılmasını engeller.
_validate_safe_modify_dir() {
    local target_dir="${1:-}"
    local resolved_dir

    validate_target_dir "$target_dir" || return "$SCAN_EXIT_ERROR"

    resolved_dir="$(cd -P -- "$target_dir" 2>/dev/null && pwd -P)" || {
        printf 'HATA: Hedef dizinin gerçek yolu çözümlenemedi: %s\n' "$target_dir" >&2
        _perm_log "ERROR" "Hedef dizinin gerçek yolu çözümlenemedi: $target_dir"
        return "$SCAN_EXIT_ERROR"
    }

    case "$resolved_dir" in
        /|/bin|/bin/*|/boot|/boot/*|/dev|/dev/*|/etc|/etc/*|/lib|/lib/*|/lib64|/lib64/*|/proc|/proc/*|/root|/root/*|/run|/run/*|/sbin|/sbin/*|/sys|/sys/*|/usr|/usr/*|/var|/var/*)
            printf 'HATA: Güvenlik nedeniyle kritik sistem dizininde izin değişikliği engellendi: %s\n' "$resolved_dir" >&2
            _perm_log "ERROR" "Kritik sistem dizininde izin değişikliği engellendi: $resolved_dir"
            return "$SCAN_EXIT_ERROR"
            ;;
    esac

    return 0
}

# Şablon adına göre dizin, normal dosya ve betik izinlerini döndürür.
_resolve_template_modes() {
    local template_name="$1"

    case "$template_name" in
        strict)
            printf '700 600 700'
            ;;
        standard)
            printf '755 644 755'
            ;;
        shared)
            printf '750 640 750'
            ;;
        *)
            return 1
            ;;
    esac
}

# Herkese yazılabilir normal dosyalardan diğerlerinin yazma iznini (o-w) kaldırır.
# Kullanım: fix_world_writable <hedef_dizin> [dry-run|apply]
# Dönüş kodları: 0 = tam, 2 = kısmi, 1 = hata.
fix_world_writable() {
    local target_dir="${1:-}"
    local mode="${2:-dry-run}"
    local scan_rc=0
    local file_path
    local current_mode
    local current_oct
    local new_oct
    local target_mode

    PERM_CHANGED_ITEMS=()
    PERM_FAILED_ITEMS=()
    PERM_SKIPPED_COUNT=0
    PERM_ACTION_STATUS="error"

    if [[ "$mode" != "dry-run" && "$mode" != "apply" ]]; then
        printf 'HATA: Geçersiz çalışma kipi: %s (dry-run veya apply olmalı)\n' "$mode" >&2
        return "$SCAN_EXIT_ERROR"
    fi

    _validate_safe_modify_dir "$target_dir" || return "$SCAN_EXIT_ERROR"

    _perm_log "INFO" "Herkese yazılabilir dosya düzeltme başlatıldı: $target_dir (kip=$mode)"

    scan_world_writable "$target_dir" || scan_rc=$?
    if [[ "$scan_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        return "$SCAN_EXIT_ERROR"
    fi

    for file_path in "${WORLD_WRITABLE_FILES[@]}"; do
        # Ek güvenlik: sembolik bağlantılara asla chmod uygulama
        if [[ -L "$file_path" || ! -f "$file_path" ]]; then
            PERM_SKIPPED_COUNT=$((PERM_SKIPPED_COUNT + 1))
            continue
        fi

        current_mode="$(stat -c '%a' -- "$file_path" 2>/dev/null)" || {
            PERM_FAILED_ITEMS+=("İzin bilgisi okunamadı: $file_path")
            _perm_log "WARN" "İzin bilgisi okunamadı: $file_path"
            continue
        }

        current_oct=$((8#$current_mode))
        new_oct=$((current_oct & ~8#0002))
        printf -v target_mode '%03o' "$new_oct"

        if [[ "$mode" == "apply" ]]; then
            if chmod o-w -- "$file_path" 2>/dev/null; then
                PERM_CHANGED_ITEMS+=("[$current_mode -> $target_mode] $file_path")
                _perm_log "INFO" "İzin düzeltildi ($current_mode -> $target_mode): $file_path"
            else
                PERM_FAILED_ITEMS+=("İzin değiştirilemedi (chmod başarısız): $file_path")
                printf 'UYARI: İzin değiştirilemedi: %s\n' "$file_path" >&2
                _perm_log "WARN" "İzin değiştirilemedi: $file_path"
            fi
        else
            PERM_CHANGED_ITEMS+=("[$current_mode -> $target_mode] $file_path")
        fi
    done

    if [[ "$scan_rc" -eq "$SCAN_EXIT_PARTIAL" || "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 || "${#PERM_FAILED_ITEMS[@]}" -gt 0 ]]; then
        PERM_ACTION_STATUS="partial"
        _perm_log "WARN" "Herkese yazılabilir düzeltme kısmi tamamlandı: $target_dir (durum=$PERM_ACTION_STATUS, kip=$mode, öğe=${#PERM_CHANGED_ITEMS[@]}, başarısız=${#PERM_FAILED_ITEMS[@]})"
        return "$SCAN_EXIT_PARTIAL"
    fi

    PERM_ACTION_STATUS="ok"
    _perm_log "INFO" "Herkese yazılabilir düzeltme tamamlandı: $target_dir (durum=$PERM_ACTION_STATUS, kip=$mode, öğe=${#PERM_CHANGED_ITEMS[@]})"
    return "$SCAN_EXIT_OK"
}

# Hedef dizine güvenli izin şablonu (strict, standard, shared) uygular.
# Kullanım: apply_permission_template <hedef_dizin> <şablon> [dry-run|apply]
# Dönüş kodları: 0 = tam, 2 = kısmi, 1 = hata.
apply_permission_template() {
    local target_dir="${1:-}"
    local template_name="${2:-$DEFAULT_TEMPLATE}"
    local mode="${3:-dry-run}"
    local modes_str
    local dir_mode
    local file_mode
    local script_mode
    local search_dir
    local out_file
    local err_file
    local find_rc=0
    local err_rc=0
    local item_path
    local current_mode
    local target_mode

    PERM_CHANGED_ITEMS=()
    PERM_FAILED_ITEMS=()
    PERM_SKIPPED_COUNT=0
    SCAN_ACCESS_ERRORS=()
    PERM_ACTION_STATUS="error"

    if [[ "$mode" != "dry-run" && "$mode" != "apply" ]]; then
        printf 'HATA: Geçersiz çalışma kipi: %s (dry-run veya apply olmalı)\n' "$mode" >&2
        return "$SCAN_EXIT_ERROR"
    fi

    if ! modes_str="$(_resolve_template_modes "$template_name")"; then
        printf 'HATA: Geçersiz izin şablonu: %s (geçerli şablonlar: strict, standard, shared)\n' "$template_name" >&2
        _perm_log "ERROR" "Geçersiz izin şablonu: $template_name"
        return "$SCAN_EXIT_ERROR"
    fi

    read -r dir_mode file_mode script_mode <<< "$modes_str"

    _validate_safe_modify_dir "$target_dir" || return "$SCAN_EXIT_ERROR"

    _perm_log "INFO" "İzin şablonu başlatıldı: $target_dir (şablon=$template_name, kip=$mode)"

    search_dir="$(_safe_find_path "$target_dir")"
    out_file="$(_create_temp_file)" || return "$SCAN_EXIT_ERROR"
    err_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        return "$SCAN_EXIT_ERROR"
    }

    # -depth ile önce iç dosyalar, sonra kapsayan dizinler işlenir; iç symlink'ler takip edilmez
    find -H "$search_dir" -depth \( -type d -o -type f \) -print0 >"$out_file" 2>"$err_file" || find_rc=$?

    _process_find_errors "$err_file" "$find_rc" || err_rc=$?

    if [[ "$err_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _remove_temp_file "$out_file"
        _remove_temp_file "$err_file"
        return "$SCAN_EXIT_ERROR"
    fi

    while IFS= read -r -d '' item_path; do
        # Başlangıç hedefi dışındaki sembolik bağlantıları kesinlikle atla
        if [[ "$item_path" != "$search_dir" && -L "$item_path" ]]; then
            PERM_SKIPPED_COUNT=$((PERM_SKIPPED_COUNT + 1))
            continue
        fi

        if [[ -d "$item_path" ]]; then
            target_mode="$dir_mode"
        elif [[ -f "$item_path" ]]; then
            if is_executable_script "$item_path"; then
                target_mode="$script_mode"
            else
                target_mode="$file_mode"
            fi
        else
            PERM_SKIPPED_COUNT=$((PERM_SKIPPED_COUNT + 1))
            continue
        fi

        current_mode="$(stat -L -c '%a' -- "$item_path" 2>/dev/null)" || {
            PERM_FAILED_ITEMS+=("İzin bilgisi okunamadı: $item_path")
            _perm_log "WARN" "İzin bilgisi okunamadı: $item_path"
            continue
        }

        if [[ "$current_mode" == "$target_mode" ]]; then
            PERM_SKIPPED_COUNT=$((PERM_SKIPPED_COUNT + 1))
            continue
        fi

        if [[ "$mode" == "apply" ]]; then
            if chmod "$target_mode" -- "$item_path" 2>/dev/null; then
                PERM_CHANGED_ITEMS+=("[$current_mode -> $target_mode] $item_path")
                _perm_log "INFO" "Şablon ($template_name) uygulandı ($current_mode -> $target_mode): $item_path"
            else
                PERM_FAILED_ITEMS+=("İzin değiştirilemedi ($target_mode): $item_path")
                printf 'UYARI: İzin değiştirilemedi: %s\n' "$item_path" >&2
                _perm_log "WARN" "İzin değiştirilemedi ($target_mode): $item_path"
            fi
        else
            PERM_CHANGED_ITEMS+=("[$current_mode -> $target_mode] $item_path")
        fi
    done < "$out_file"

    _remove_temp_file "$out_file"
    _remove_temp_file "$err_file"

    if [[ "$err_rc" -eq "$SCAN_EXIT_PARTIAL" || "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 || "${#PERM_FAILED_ITEMS[@]}" -gt 0 ]]; then
        PERM_ACTION_STATUS="partial"
        _perm_log "WARN" "İzin şablonu kısmi tamamlandı: $target_dir (durum=$PERM_ACTION_STATUS, şablon=$template_name, kip=$mode, öğe=${#PERM_CHANGED_ITEMS[@]}, atlanan=$PERM_SKIPPED_COUNT, başarısız=${#PERM_FAILED_ITEMS[@]})"
        return "$SCAN_EXIT_PARTIAL"
    fi

    PERM_ACTION_STATUS="ok"
    _perm_log "INFO" "İzin şablonu tamamlandı: $target_dir (durum=$PERM_ACTION_STATUS, şablon=$template_name, kip=$mode, öğe=${#PERM_CHANGED_ITEMS[@]}, atlanan=$PERM_SKIPPED_COUNT)"
    return "$SCAN_EXIT_OK"
}

# Hedef dizindeki dosya ve dizinlerin sahipliğini kontrollü şekilde değiştirir.
# Kullanım: change_ownership <hedef_dizin> <kullanıcı[:grup]|:grup> [dry-run|apply]
# Dönüş kodları: 0 = tam, 2 = kısmi, 1 = hata.
change_ownership() {
    local target_dir="${1:-}"
    local owner_spec="${2:-}"
    local mode="${3:-dry-run}"
    local req_user=""
    local req_group=""
    local search_dir
    local out_file
    local err_file
    local find_rc=0
    local err_rc=0
    local item_path
    local cur_user
    local cur_group
    local new_user
    local new_group

    PERM_CHANGED_ITEMS=()
    PERM_FAILED_ITEMS=()
    PERM_SKIPPED_COUNT=0
    SCAN_ACCESS_ERRORS=()
    PERM_ACTION_STATUS="error"

    if [[ "$mode" != "dry-run" && "$mode" != "apply" ]]; then
        printf 'HATA: Geçersiz çalışma kipi: %s (dry-run veya apply olmalı)\n' "$mode" >&2
        return "$SCAN_EXIT_ERROR"
    fi

    if [[ -z "$owner_spec" || ! "$owner_spec" =~ ^([a-zA-Z0-9._-]+)?(:[a-zA-Z0-9._-]+)?$ || "$owner_spec" == ":" ]]; then
        printf 'HATA: Geçersiz sahiplik biçimi: %s (örnek: kullanici, kullanici:grup veya :grup)\n' "$owner_spec" >&2
        _perm_log "ERROR" "Geçersiz sahiplik biçimi: $owner_spec"
        return "$SCAN_EXIT_ERROR"
    fi

    if [[ "$owner_spec" == *:* ]]; then
        req_user="${owner_spec%%:*}"
        req_group="${owner_spec#*:}"
    else
        req_user="$owner_spec"
    fi

    if [[ -n "$req_user" ]] && ! id -u "$req_user" >/dev/null 2>&1; then
        printf 'HATA: Sistemde böyle bir kullanıcı bulunamadı: %s\n' "$req_user" >&2
        _perm_log "ERROR" "Kullanıcı bulunamadı: $req_user"
        return "$SCAN_EXIT_ERROR"
    fi

    if [[ -n "$req_group" ]] && ! getent group "$req_group" >/dev/null 2>&1; then
        printf 'HATA: Sistemde böyle bir grup bulunamadı: %s\n' "$req_group" >&2
        _perm_log "ERROR" "Grup bulunamadı: $req_group"
        return "$SCAN_EXIT_ERROR"
    fi

    _validate_safe_modify_dir "$target_dir" || return "$SCAN_EXIT_ERROR"

    _perm_log "INFO" "Sahiplik güncelleme başlatıldı: $target_dir (hedef=$owner_spec, kip=$mode)"

    search_dir="$(_safe_find_path "$target_dir")"
    out_file="$(_create_temp_file)" || return "$SCAN_EXIT_ERROR"
    err_file="$(_create_temp_file)" || {
        _remove_temp_file "$out_file"
        return "$SCAN_EXIT_ERROR"
    }

    find -H "$search_dir" -depth \( -type d -o -type f \) -print0 >"$out_file" 2>"$err_file" || find_rc=$?
    _process_find_errors "$err_file" "$find_rc" || err_rc=$?

    if [[ "$err_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _remove_temp_file "$out_file"
        _remove_temp_file "$err_file"
        return "$SCAN_EXIT_ERROR"
    fi

    while IFS= read -r -d '' item_path; do
        if [[ "$item_path" != "$search_dir" && -L "$item_path" ]]; then
            PERM_SKIPPED_COUNT=$((PERM_SKIPPED_COUNT + 1))
            continue
        fi

        cur_user="$(stat -L -c '%U' -- "$item_path" 2>/dev/null)" || {
            PERM_FAILED_ITEMS+=("Sahiplik bilgisi okunamadı: $item_path")
            continue
        }
        cur_group="$(stat -L -c '%G' -- "$item_path" 2>/dev/null)" || {
            PERM_FAILED_ITEMS+=("Grup bilgisi okunamadı: $item_path")
            continue
        }

        new_user="${req_user:-$cur_user}"
        new_group="${req_group:-$cur_group}"

        if [[ "$cur_user" == "$new_user" && "$cur_group" == "$new_group" ]]; then
            PERM_SKIPPED_COUNT=$((PERM_SKIPPED_COUNT + 1))
            continue
        fi

        if [[ "$mode" == "apply" ]]; then
            if chown -- "$owner_spec" "$item_path" 2>/dev/null; then
                PERM_CHANGED_ITEMS+=("[$cur_user:$cur_group -> $new_user:$new_group] $item_path")
                _perm_log "INFO" "Sahiplik değiştirildi ($cur_user:$cur_group -> $new_user:$new_group): $item_path"
            else
                PERM_FAILED_ITEMS+=("Sahiplik değiştirilemedi (yetki gerekebilir): $item_path")
                printf 'UYARI: Sahiplik değiştirilemedi: %s\n' "$item_path" >&2
                _perm_log "WARN" "Sahiplik değiştirilemedi ($owner_spec): $item_path"
            fi
        else
            PERM_CHANGED_ITEMS+=("[$cur_user:$cur_group -> $new_user:$new_group] $item_path")
        fi
    done < "$out_file"

    _remove_temp_file "$out_file"
    _remove_temp_file "$err_file"

    if [[ "$err_rc" -eq "$SCAN_EXIT_PARTIAL" || "${#SCAN_ACCESS_ERRORS[@]}" -gt 0 || "${#PERM_FAILED_ITEMS[@]}" -gt 0 ]]; then
        PERM_ACTION_STATUS="partial"
        _perm_log "WARN" "Sahiplik güncelleme kısmi tamamlandı: $target_dir (durum=$PERM_ACTION_STATUS, hedef=$owner_spec, kip=$mode, öğe=${#PERM_CHANGED_ITEMS[@]}, başarısız=${#PERM_FAILED_ITEMS[@]})"
        return "$SCAN_EXIT_PARTIAL"
    fi

    PERM_ACTION_STATUS="ok"
    _perm_log "INFO" "Sahiplik güncelleme tamamlandı: $target_dir (durum=$PERM_ACTION_STATUS, hedef=$owner_spec, kip=$mode, öğe=${#PERM_CHANGED_ITEMS[@]}, atlanan=$PERM_SKIPPED_COUNT)"
    return "$SCAN_EXIT_OK"
}
