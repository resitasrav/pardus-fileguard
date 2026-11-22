#!/bin/bash

# Pardus FileGuard
# Temel loglama modülü

# Varsayılan log dizini (ortam değişkeni veya çağırıcı tarafından değiştirilebilir)
: "${PROJECT_ROOT:=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
: "${LOG_DIR:=$PROJECT_ROOT/logs}"

# Güncel LOG_DIR veya özel LOG_FILE değerine göre log dosya yolunu belirler.
_resolve_log_file() {
    if [[ -n "${LOG_FILE:-}" ]]; then
        printf '%s' "$LOG_FILE"
    else
        printf '%s/fileguard.log' "$LOG_DIR"
    fi
}

# Log dizininin güvenli izinlerle (700) hazır olduğunu doğrular.
init_logger() {
    local target_file
    local target_dir

    target_file="$(_resolve_log_file)"
    target_dir="$(dirname -- "$target_file")"

    if [[ ! -d "$target_dir" ]]; then
        if ! (umask 077 && mkdir -p -- "$target_dir") 2>/dev/null; then
            printf 'UYARI: Log dizini oluşturulamadı: %s\n' "$target_dir" >&2
            return 1
        fi
    fi

    return 0
}

# Tarih ve saat bilgisiyle güvenli izinli (600) log kaydı yazar.
# Kullanım: log_message <SEVİYE> <MESAJ>
log_message() {
    local level="${1:-INFO}"
    local message="${2:-}"
    local timestamp
    local log_file

    if [[ -z "$message" ]]; then
        return 1
    fi

    init_logger || return 1

    log_file="$(_resolve_log_file)"
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"

    if ! (umask 077 && printf '[%s] [%s] %s\n' "$timestamp" "$level" "$message" >> "$log_file") 2>/dev/null; then
        printf 'UYARI: Log dosyasına yazılamadı: %s\n' "$log_file" >&2
        return 1
    fi

    return 0
}

log_info() {
    log_message "INFO" "$1"
}

log_warn() {
    log_message "WARN" "$1"
}

log_error() {
    log_message "ERROR" "$1"
}
