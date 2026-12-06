#!/bin/bash

# Pardus FileGuard
# whiptail tabanlı terminal arayüzü (TUI) modülü

TUI_TITLE="Pardus FileGuard"

# whiptail'in Türkçe UTF-8 karakterleri kesmeden göstermesi için yerel ayarı doğrular.
_tui_ensure_utf8_locale() {
    local charmap=""

    if command -v locale >/dev/null 2>&1; then
        charmap="$(locale charmap 2>/dev/null || true)"
    fi

    if [[ "$charmap" != "UTF-8" ]]; then
        export LANG="C.UTF-8"
        export LC_CTYPE="C.UTF-8"
        if [[ -n "${LC_ALL:-}" ]]; then
            export LC_ALL="C.UTF-8"
        fi
    fi
}

# whiptail kurulumunu ve etkileşimli terminal ortamını kontrol eder.
_tui_check_deps() {
    if ! command -v whiptail >/dev/null 2>&1; then
        printf 'HATA: whiptail aracı bulunamadı.\n' >&2
        printf 'Kurulum için: sudo apt install whiptail\n' >&2
        return 1
    fi

    if [[ -z "${FILEGUARD_FORCE_TUI:-}" && ( ! -t 0 || ! -t 1 ) ]]; then
        printf 'HATA: TUI modu için etkileşimli terminal (TTY) gereklidir. Komut satırı için --cli veya --scan kullanın.\n' >&2
        return 1
    fi

    _tui_ensure_utf8_locale
    return 0
}

_tui_msg() {
    local title="$1"
    local text="$2"

    whiptail --title "$title" --msgbox "$text" 16 74
}

_tui_textbox() {
    local title="$1"
    local file_path="$2"

    whiptail --title "$title" --scrolltext --textbox "$file_path" 22 78
}

_tui_yesno() {
    local title="$1"
    local question="$2"

    whiptail --title "$title" --yesno "$question" 12 74
}

_tui_input() {
    local title="$1"
    local prompt="$2"
    local default_val="${3:-}"

    whiptail --title "$title" --inputbox "$prompt" 12 74 "$default_val" 3>&1 1>&2 2>&3
}

# Rapor veya hata içeriğini geçici hata dosyasından okuyarak gösterir.
_tui_show_error_file() {
    local title="$1"
    local err_file="$2"
    local fallback_msg="$3"
    local err_text=""

    if [[ -s "$err_file" ]]; then
        err_text="$(cat -- "$err_file")"
    else
        err_text="$fallback_msg"
    fi

    _tui_msg "$title" "$err_text"
}

# En son oluşturulan temel çizgi dosyasını öneri olarak bulur.
_tui_latest_baseline() {
    local latest=""

    if [[ -d "${BASELINE_DIR:-}" ]]; then
        latest="$(find "$BASELINE_DIR" -maxdepth 1 -type f -name '*.sha256' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -n 1 | cut -d' ' -f2-)"
    fi
    printf '%s' "$latest"
}

# 1) Dizin İzin Taraması
_tui_action_scan() {
    local target_dir
    local err_tmp
    local scan_rc=0

    target_dir="$(_tui_input "$TUI_TITLE - Dizin Taraması" "Taranacak dizin yolunu girin:" "$PWD")" || return 0
    [[ -z "$target_dir" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    run_permission_scan "$target_dir" 2>"$err_tmp" || scan_rc=$?
    if [[ "$scan_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Tarama başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if generate_scan_report "$target_dir" 2>>"$err_tmp"; then
        _tui_textbox "$TUI_TITLE - Tarama Raporu" "$LAST_REPORT_FILE"
    else
        _tui_show_error_file "$TUI_TITLE - Rapor Hatası" "$err_tmp" "Rapor oluşturulamadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 2) Herkese Yazılabilir Dosyaları Düzeltme (önce önizleme, onaylı uygulama)
_tui_action_fix() {
    local target_dir
    local err_tmp
    local fix_rc=0

    target_dir="$(_tui_input "$TUI_TITLE - İzin Düzeltme" "Herkese yazılabilir dosyaları düzeltilecek dizini girin:" "$PWD")" || return 0
    [[ -z "$target_dir" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    # Önce önizleme (dry-run)
    fix_world_writable "$target_dir" "dry-run" 2>"$err_tmp" || fix_rc=$?
    if [[ "$fix_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Önizleme başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    generate_permission_action_report "$target_dir" "Herkese yazılabilir dosyaları düzeltme (o-w)" "dry-run" 2>>"$err_tmp" || true
    if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
        _tui_textbox "$TUI_TITLE - Düzeltme Önizlemesi" "$LAST_REPORT_FILE"
    fi

    if [[ "${#PERM_CHANGED_ITEMS[@]}" -eq 0 ]]; then
        _tui_msg "$TUI_TITLE - Bilgi" "Düzeltilecek herkese yazılabilir dosya bulunamadı."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if _tui_yesno "$TUI_TITLE - Onay" "Toplam ${#PERM_CHANGED_ITEMS[@]} dosyadan diğerlerinin yazma izni (o-w) kaldırılsın mı?"; then
        fix_rc=0
        : > "$err_tmp"
        fix_world_writable "$target_dir" "apply" 2>"$err_tmp" || fix_rc=$?
        if [[ "$fix_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
            _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "İzin düzeltme başarısız oldu."
        else
            generate_permission_action_report "$target_dir" "Herkese yazılabilir dosyaları düzeltme (o-w)" "apply" 2>>"$err_tmp" || true
            if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
                _tui_textbox "$TUI_TITLE - Uygulama Raporu" "$LAST_REPORT_FILE"
            fi
        fi
    else
        _tui_msg "$TUI_TITLE - İptal" "İşlem iptal edildi. Dosya izinlerinde değişiklik yapılmadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 3) Güvenli İzin Şablonu Uygulama (önce önizleme, onaylı uygulama)
_tui_action_template() {
    local target_dir
    local template_name
    local err_tmp
    local tpl_rc=0

    target_dir="$(_tui_input "$TUI_TITLE - İzin Şablonu" "Güvenli izin şablonu uygulanacak dizini girin:" "$PWD")" || return 0
    [[ -z "$target_dir" ]] && return 0

    template_name="$(whiptail --title "$TUI_TITLE - Şablon Seçimi" \
        --menu "Uygulanacak güvenli izin şablonunu seçin:" 15 74 3 \
        "strict"   "Sıkı (Dizin: 700, Dosya: 600, Betik: 700)" \
        "standard" "Standart (Dizin: 755, Dosya: 644, Betik: 755)" \
        "shared"   "Paylaşımlı (Dizin: 750, Dosya: 640, Betik: 750)" \
        3>&1 1>&2 2>&3)" || return 0

    err_tmp="$(_create_temp_file)" || return 1

    apply_permission_template "$target_dir" "$template_name" "dry-run" 2>"$err_tmp" || tpl_rc=$?
    if [[ "$tpl_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Şablon önizlemesi başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    generate_permission_action_report "$target_dir" "Güvenli izin şablonu: $template_name" "dry-run" 2>>"$err_tmp" || true
    if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
        _tui_textbox "$TUI_TITLE - Şablon Önizlemesi ($template_name)" "$LAST_REPORT_FILE"
    fi

    if [[ "${#PERM_CHANGED_ITEMS[@]}" -eq 0 ]]; then
        _tui_msg "$TUI_TITLE - Bilgi" "Tüm dosya ve dizinler zaten '$template_name' şablonuna uygun."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if _tui_yesno "$TUI_TITLE - Onay" "Toplam ${#PERM_CHANGED_ITEMS[@]} öğeye '$template_name' şablonu uygulansın mı?"; then
        tpl_rc=0
        : > "$err_tmp"
        apply_permission_template "$target_dir" "$template_name" "apply" 2>"$err_tmp" || tpl_rc=$?
        if [[ "$tpl_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
            _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Şablon uygulanamadı."
        else
            generate_permission_action_report "$target_dir" "Güvenli izin şablonu: $template_name" "apply" 2>>"$err_tmp" || true
            if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
                _tui_textbox "$TUI_TITLE - Şablon Raporu ($template_name)" "$LAST_REPORT_FILE"
            fi
        fi
    else
        _tui_msg "$TUI_TITLE - İptal" "İşlem iptal edildi. Dosya izinlerinde değişiklik yapılmadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 4) SHA-256 Temel Çizgi Oluşturma
_tui_action_baseline() {
    local target_dir
    local err_tmp
    local base_rc=0
    local msg

    target_dir="$(_tui_input "$TUI_TITLE - SHA-256 Temel Çizgi" "SHA-256 temel çizgisi oluşturulacak dizini girin:" "$PWD")" || return 0
    [[ -z "$target_dir" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    create_integrity_baseline "$target_dir" "" 2>"$err_tmp" || base_rc=$?
    if [[ "$base_rc" -eq "$INTEGRITY_EXIT_ERROR" ]]; then
        _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Temel çizgi oluşturulamadı."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    msg="Taranan dizin: $target_dir\nKaydedilen dosya sayısı: $INTEGRITY_BASELINED_COUNT\nTemel çizgi dosyası:\n$LAST_BASELINE_FILE"
    if [[ "$base_rc" -eq "$INTEGRITY_EXIT_PARTIAL" ]]; then
        msg="${msg}\n\nUYARI: Bazı dosya veya dizinlere erişilemediği için kısmi oluşturuldu."
    fi

    _tui_msg "$TUI_TITLE - Temel Çizgi Hazır" "$msg"
    _remove_temp_file "$err_tmp"
}

# 5) SHA-256 Bütünlük Doğrulama
_tui_action_verify() {
    local target_dir
    local default_base
    local baseline_file
    local err_tmp
    local verify_rc=0

    target_dir="$(_tui_input "$TUI_TITLE - Bütünlük Doğrulama" "Doğrulanacak dizin yolunu girin:" "$PWD")" || return 0
    [[ -z "$target_dir" ]] && return 0

    default_base="$(_tui_latest_baseline)"
    baseline_file="$(_tui_input "$TUI_TITLE - Temel Çizgi Dosyası" "Karşılaştırılacak .sha256 temel çizgi dosyasının yolunu girin:" "$default_base")" || return 0
    [[ -z "$baseline_file" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    verify_integrity "$target_dir" "$baseline_file" 2>"$err_tmp" || verify_rc=$?
    if [[ "$verify_rc" -eq "$INTEGRITY_EXIT_ERROR" ]]; then
        _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Bütünlük doğrulaması başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if generate_integrity_report "$target_dir" "$baseline_file" 2>>"$err_tmp"; then
        _tui_textbox "$TUI_TITLE - Bütünlük Raporu" "$LAST_REPORT_FILE"
    else
        _tui_show_error_file "$TUI_TITLE - Rapor Hatası" "$err_tmp" "Bütünlük raporu oluşturulamadı."
    fi

    _remove_temp_file "$err_tmp"
}

# 6) Son Raporları Görüntüleme
_tui_action_reports() {
    local menu_items=()
    local report_paths=()
    local line
    local idx=1
    local selected
    local selected_path

    if [[ ! -d "${REPORT_DIR:-}" ]]; then
        _tui_msg "$TUI_TITLE - Raporlar" "Henüz oluşturulmuş rapor bulunamadı."
        return 0
    fi

    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        report_paths+=("$line")
        menu_items+=("$idx" "$(basename -- "$line")")
        idx=$((idx + 1))
        [[ "$idx" -gt 15 ]] && break
    done < <(find "$REPORT_DIR" -maxdepth 1 -type f -name '*.txt' -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2-)

    if [[ "${#report_paths[@]}" -eq 0 ]]; then
        _tui_msg "$TUI_TITLE - Raporlar" "Henüz oluşturulmuş rapor bulunamadı."
        return 0
    fi

    selected="$(whiptail --title "$TUI_TITLE - Son Raporlar" \
        --menu "Görüntülemek istediğiniz raporu seçin:" 20 74 10 \
        "${menu_items[@]}" 3>&1 1>&2 2>&3)" || return 0

    selected_path="${report_paths[$((selected - 1))]}"
    if [[ -f "$selected_path" ]]; then
        _tui_textbox "$TUI_TITLE - $(basename -- "$selected_path")" "$selected_path"
    fi
}

# 7) Log Kayıtlarını Görüntüleme
_tui_action_logs() {
    local log_file
    local view_tmp

    log_file="$(_resolve_log_file)"
    if [[ ! -s "$log_file" ]]; then
        _tui_msg "$TUI_TITLE - Loglar" "Henüz log kaydı bulunamadı:\n$log_file"
        return 0
    fi

    view_tmp="$(_create_temp_file)" || return 1
    tail -n 100 -- "$log_file" > "$view_tmp"
    _tui_textbox "$TUI_TITLE - Son Log Kayıtları" "$view_tmp"
    _remove_temp_file "$view_tmp"
}

# Ana TUI döngüsü
tui_run() {
    local choice

    _tui_check_deps || return 1

    while true; do
        choice="$(whiptail --title "$TUI_TITLE - Terminal Arayüzü" \
            --menu "Yapmak istediğiniz işlemi seçin:" 19 74 8 \
            "1" "Dizin İzin Taraması (--scan)" \
            "2" "Herkese Yazılabilir Dosyaları Düzelt (--fix)" \
            "3" "Güvenli İzin Şablonu Uygula (--template)" \
            "4" "SHA-256 Temel Çizgi Oluştur (--baseline)" \
            "5" "SHA-256 Bütünlük Doğrulama (--verify)" \
            "6" "Son Raporları Görüntüle" \
            "7" "Log Kayıtlarını Görüntüle" \
            "0" "Çıkış" \
            3>&1 1>&2 2>&3)" || break

        case "$choice" in
            1) _tui_action_scan ;;
            2) _tui_action_fix ;;
            3) _tui_action_template ;;
            4) _tui_action_baseline ;;
            5) _tui_action_verify ;;
            6) _tui_action_reports ;;
            7) _tui_action_logs ;;
            0) break ;;
        esac
    done

    return 0
}
