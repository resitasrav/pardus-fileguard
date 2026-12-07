#!/bin/bash

# Pardus FileGuard
# Cron tabanlı zamanlanmış tarama yönetim modülü

: "${PROJECT_ROOT:=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
: "${DEFAULT_CRON_SCHEDULE:=daily}"

CRON_MARKER="# PARDUS-FILEGUARD"
CRON_JOBS=()

if ! declare -F validate_target_dir >/dev/null 2>&1; then
    # shellcheck source=core/permissions.sh
    source "$PROJECT_ROOT/core/permissions.sh"
fi

# crontab aracının sistemde kurulu olduğunu doğrular.
_require_crontab() {
    if ! command -v crontab >/dev/null 2>&1; then
        printf 'HATA: crontab aracı bulunamadı.\n' >&2
        printf 'Kurulum için: sudo apt install cron\n' >&2
        _perm_log "ERROR" "crontab aracı bulunamadı."
        return 1
    fi
    return 0
}

# Hazır zamanlama adlarını veya 5 alanlı cron ifadesini doğrular ve çözümler.
_resolve_cron_schedule() {
    local input="${1:-$DEFAULT_CRON_SCHEDULE}"
    local expr=""
    local f1 f2 f3 f4 f5 extra

    case "$input" in
        hourly|saatlik)
            expr="0 * * * *"
            ;;
        daily|gunluk|günlük)
            expr="0 3 * * *"
            ;;
        weekly|haftalik|haftalık)
            expr="0 3 * * 0"
            ;;
        *)
            expr="$input"
            ;;
    esac

    # Tam 5 alan ve yalnızca güvenli cron karakterleri (komut enjeksiyonunu önler)
    read -r f1 f2 f3 f4 f5 extra <<< "$expr"
    if [[ -z "$f1" || -z "$f2" || -z "$f3" || -z "$f4" || -z "$f5" || -n "$extra" ]]; then
        return 1
    fi

    local field
    for field in "$f1" "$f2" "$f3" "$f4" "$f5"; do
        if [[ ! "$field" =~ ^[0-9*,/-]+$ ]]; then
            return 1
        fi
    done

    printf '%s %s %s %s %s' "$f1" "$f2" "$f3" "$f4" "$f5"
    return 0
}

# Mevcut kullanıcı crontab'ındaki Pardus FileGuard görevlerini CRON_JOBS dizisine yükler.
cron_list_jobs() {
    local line

    CRON_JOBS=()
    _require_crontab || return 1

    while IFS= read -r line; do
        if [[ "$line" == *"$CRON_MARKER"* ]]; then
            CRON_JOBS+=("$line")
        fi
    done < <(crontab -l 2>/dev/null || true)

    return 0
}

# Hedef dizin için zamanlanmış --scan cron görevi ekler.
# Kullanım: cron_add_job <hedef_dizin> [hourly|daily|weekly|"0 3 * * *"]
cron_add_job() {
    local target_dir="${1:-}"
    local schedule_input="${2:-$DEFAULT_CRON_SCHEDULE}"
    local schedule_expr
    local abs_target
    local quoted_main
    local quoted_target
    local new_entry
    local current_cron
    local tmp_cron
    local line

    _require_crontab || return 1
    validate_target_dir "$target_dir" || return 1

    if ! schedule_expr="$(_resolve_cron_schedule "$schedule_input")"; then
        printf 'HATA: Geçersiz cron zamanlaması: %s\n' "$schedule_input" >&2
        printf 'Geçerli örnekler: hourly, daily, weekly veya "0 3 * * *"\n' >&2
        _perm_log "ERROR" "Geçersiz cron zamanlaması: $schedule_input"
        return 1
    fi

    abs_target="$(cd -P -- "$target_dir" 2>/dev/null && pwd -P)" || {
        printf 'HATA: Hedef dizinin tam yolu çözümlenemedi: %s\n' "$target_dir" >&2
        return 1
    }

    if [[ "$abs_target" == *$'\n'* || "$abs_target" == *$'\r'* ]]; then
        printf 'HATA: Hedef dizin yolu cron satırı için geçersiz karakter içeriyor.\n' >&2
        return 1
    fi

    printf -v quoted_main '%q' "$PROJECT_ROOT/main.sh"
    printf -v quoted_target '%q' "$abs_target"
    new_entry="${schedule_expr} /bin/bash ${quoted_main} --scan ${quoted_target} >/dev/null 2>&1 ${CRON_MARKER}"

    current_cron="$(crontab -l 2>/dev/null || true)"

    # Aynı görev zaten ekliyse tekrar ekleme
    while IFS= read -r line; do
        if [[ "$line" == "$new_entry" ]]; then
            printf 'BİLGİ: Bu cron görevi zaten kayıtlı.\n'
            _perm_log "INFO" "Cron görevi zaten mevcut: $abs_target ($schedule_expr)"
            return 0
        fi
    done <<< "$current_cron"

    tmp_cron="$(_create_temp_file)" || return 1
    {
        if [[ -n "$current_cron" ]]; then
            printf '%s\n' "$current_cron"
        fi
        printf '%s\n' "$new_entry"
    } > "$tmp_cron"

    if ! crontab "$tmp_cron" 2>/dev/null; then
        printf 'HATA: Crontab güncellenemedi.\n' >&2
        _perm_log "ERROR" "Crontab güncellenemedi."
        _remove_temp_file "$tmp_cron"
        return 1
    fi

    _remove_temp_file "$tmp_cron"
    _perm_log "INFO" "Cron görevi eklendi: $abs_target ($schedule_expr)"
    return 0
}

# Yalnızca Pardus FileGuard tarafından eklenen cron görevlerini güvenli biçimde kaldırır.
cron_remove_jobs() {
    local current_cron
    local tmp_cron
    local line
    local removed_count=0

    _require_crontab || return 1

    current_cron="$(crontab -l 2>/dev/null || true)"
    if [[ -z "$current_cron" ]]; then
        return 0
    fi

    tmp_cron="$(_create_temp_file)" || return 1

    while IFS= read -r line; do
        if [[ "$line" == *"$CRON_MARKER"* ]]; then
            removed_count=$((removed_count + 1))
        else
            printf '%s\n' "$line" >> "$tmp_cron"
        fi
    done <<< "$current_cron"

    if [[ "$removed_count" -eq 0 ]]; then
        _remove_temp_file "$tmp_cron"
        return 0
    fi

    if ! crontab "$tmp_cron" 2>/dev/null; then
        printf 'HATA: Crontab güncellenemedi.\n' >&2
        _perm_log "ERROR" "Cron görevleri kaldırılırken hata oluştu."
        _remove_temp_file "$tmp_cron"
        return 1
    fi

    _remove_temp_file "$tmp_cron"
    _perm_log "INFO" "Pardus FileGuard cron görevleri kaldırıldı (adet=$removed_count)"
    return 0
}
