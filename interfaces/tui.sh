#!/bin/bash

# Pardus FileGuard
# whiptail tabanlı terminal arayüzü (TUI) modülü

TUI_TITLE="Pardus FileGuard"
TUI_SELECTED_PATH=""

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

# Yeni kullanıcılar için önerilen işlem sırasını açıklar.
_tui_action_guide() {
    _tui_msg "$TUI_TITLE - Başlangıç Rehberi" "Önerilen başlangıç: Güvenlik taraması
Seçtiğiniz dizini inceler ve rapor üretir; dosya izinlerini değiştirmez.

İzin sorunu bulursanız önce düzeltme önizlemesini inceleyin. Değişiklik yalnızca ayrıca onay verdiğinizde uygulanır.

Dosya değişikliklerini izlemek için:
1. Bütünlük kaydı oluşturun (SHA-256).
2. Daha sonra aynı dizini bu kayıtla karşılaştırın.

Raporlar ve işlem kayıtları menüden tekrar açılabilir. Otomatik tarama seçtiğiniz sıklıkta salt-okunur tarama çalıştırır."
}

# En son oluşturulan temel çizgi dosyasını öneri olarak bulur.
_tui_latest_baseline() {
    local latest=""

    if [[ -d "${BASELINE_DIR:-}" ]]; then
        latest="$(find "$BASELINE_DIR" -maxdepth 1 -type f -name '*.sha256' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -n 1 | cut -d' ' -f2-)"
    fi
    printf '%s' "$latest"
}

# Bir dizinin ağaç yapısını ve dosya izinlerini geçici dosyaya yazıp pencerede gösterir.
_tui_show_tree() {
    local root_dir="${1:-$PWD}"
    local norm_dir
    local tree_tmp
    local path
    local rel
    local depth_slashes
    local indent
    local perm
    local kind
    local count=0
    local i

    if [[ ! -d "$root_dir" ]]; then
        _tui_msg "$TUI_TITLE - Hata" "Dizin bulunamadı: $root_dir"
        return 1
    fi

    norm_dir="$root_dir"
    while [[ "$norm_dir" != "/" && "$norm_dir" == */ ]]; do
        norm_dir="${norm_dir%/}"
    done

    tree_tmp="$(_create_temp_file)" || return 1
    {
        printf 'Dizin Ağacı (en fazla 3 seviye / 150 öğe)\n'
        printf 'Konum: %s\n' "$norm_dir"
        printf '%s\n\n' "===================================================="

        while IFS= read -r -d '' path; do
            count=$((count + 1))
            if [[ "$count" -gt 150 ]]; then
                printf '\n... (daha fazla öğe var, ilk 150 öğe gösterildi)\n'
                break
            fi

            perm="$(stat -c '%a' -- "$path" 2>/dev/null || printf '???')"
            if [[ "$path" == "$norm_dir" ]]; then
                printf '[d %4s] %s/\n' "$perm" "$(basename -- "$norm_dir")"
                continue
            fi

            if [[ "$norm_dir" == "/" ]]; then
                rel="${path#/}"
            else
                rel="${path#"$norm_dir"/}"
            fi

            depth_slashes="${rel//[^\/]/}"
            indent=""
            for ((i = 0; i <= ${#depth_slashes}; i++)); do
                indent+="  "
            done

            if [[ -L "$path" ]]; then
                kind="l"
                printf '%s[%s %4s] %s -> sembolik bağlantı\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
            elif [[ -d "$path" ]]; then
                kind="d"
                printf '%s[%s %4s] %s/\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
            else
                kind="f"
                printf '%s[%s %4s] %s\n' "$indent" "$kind" "$perm" "$(basename -- "$path")"
            fi
        done < <(find "$norm_dir" -maxdepth 3 -print0 2>/dev/null | LC_ALL=C sort -z)
    } > "$tree_tmp"

    _tui_textbox "$TUI_TITLE - Dizin Ağacı" "$tree_tmp"
    _remove_temp_file "$tree_tmp"
}

# Etkileşimli dizin gezgini: sonucu TUI_SELECTED_PATH değişkenine yazar.
# Not: Alt kabuk $(...) olmadan çağrılır; böylece içindeki ağaç görünümü doğrudan terminale çizilir.
_tui_browse_dir() {
    local title="$1"
    local cur_dir="${2:-$PWD}"
    local demo_dir="${PROJECT_ROOT:-$PWD}/tests/demo_playground"
    local choice
    local subdirs=()
    local menu_items=()
    local entry
    local idx
    local manual_dir

    TUI_SELECTED_PATH=""
    [[ -d "$cur_dir" ]] || cur_dir="$PWD"
    cur_dir="$(cd -P -- "$cur_dir" 2>/dev/null && pwd -P || printf '%s' "$PWD")"

    while true; do
        subdirs=()
        menu_items=(
            "SELECT" ">>> BU DİZİNİ SEÇ ($cur_dir)"
            "TREE"   "[AĞAÇ] Bu dizinin dosya yapısını ve izinlerini gör"
            "MANUAL" "[ELLE] Dizin yolunu klavyeden yaz"
        )

        if [[ -d "$demo_dir" && "$cur_dir" != "$demo_dir" ]]; then
            menu_items+=("DEMO" "[DEMO] Deneme klasörüne git (tests/demo_playground)")
        fi

        if [[ "$cur_dir" != "/" ]]; then
            menu_items+=("UP" ".. (Üst dizine çık)")
        fi

        idx=1
        while IFS= read -r -d '' entry; do
            [[ "$entry" == "$cur_dir" ]] && continue
            subdirs+=("$entry")
            menu_items+=("$idx" "[DİZİN] $(basename -- "$entry")/")
            idx=$((idx + 1))
            [[ "$idx" -gt 40 ]] && break
        done < <(find "$cur_dir" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | LC_ALL=C sort -z)

        choice="$(whiptail --title "$title" \
            --menu "Konum: $cur_dir\nAlt klasöre girmek için seçin veya 'BU DİZİNİ SEÇ' ile devam edin:" 22 78 12 \
            "${menu_items[@]}" 3>&1 1>&2 2>&3)" || return 1

        case "$choice" in
            SELECT)
                TUI_SELECTED_PATH="$cur_dir"
                return 0
                ;;
            TREE)
                _tui_show_tree "$cur_dir"
                ;;
            DEMO)
                cur_dir="$demo_dir"
                ;;
            UP)
                cur_dir="$(dirname -- "$cur_dir")"
                ;;
            MANUAL)
                manual_dir="$(_tui_input "$title" "Dizin yolunu girin:" "$cur_dir")" || continue
                if [[ -n "$manual_dir" ]]; then
                    TUI_SELECTED_PATH="$manual_dir"
                    return 0
                fi
                ;;
            *)
                if [[ "$choice" =~ ^[0-9]+$ ]] && [[ "$choice" -ge 1 && "$choice" -le "${#subdirs[@]}" ]]; then
                    cur_dir="${subdirs[$((choice - 1))]}"
                elif [[ -d "$choice" ]]; then
                    TUI_SELECTED_PATH="$choice"
                    return 0
                fi
                ;;
        esac
    done
}

# Etkileşimli dosya gezgini: sonucu TUI_SELECTED_PATH değişkenine yazar.
_tui_browse_file() {
    local title="$1"
    local cur_dir="${2:-$PWD}"
    local ext_filter="${3:-}"
    local choice
    local items=()
    local item_types=()
    local menu_items=()
    local entry
    local idx
    local manual_file
    local default_file=""

    TUI_SELECTED_PATH=""
    [[ -d "$cur_dir" ]] || cur_dir="$PWD"
    cur_dir="$(cd -P -- "$cur_dir" 2>/dev/null && pwd -P || printf '%s' "$PWD")"

    while true; do
        items=()
        item_types=()
        menu_items=("MANUAL" "[ELLE] Dosya yolunu klavyeden yaz")

        if [[ "$cur_dir" != "/" ]]; then
            menu_items+=("UP" ".. (Üst dizine çık)")
        fi

        idx=1
        while IFS= read -r -d '' entry; do
            items+=("$entry")
            item_types+=("d")
            menu_items+=("$idx" "[DİZİN] $(basename -- "$entry")/")
            idx=$((idx + 1))
            [[ "$idx" -gt 25 ]] && break
        done < <(find "$cur_dir" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | LC_ALL=C sort -z)

        while IFS= read -r -d '' entry; do
            if [[ -n "$ext_filter" && "$entry" != *"$ext_filter" ]]; then
                continue
            fi
            items+=("$entry")
            item_types+=("f")
            menu_items+=("$idx" "[DOSYA] $(basename -- "$entry")")
            idx=$((idx + 1))
            [[ "$idx" -gt 45 ]] && break
        done < <(find "$cur_dir" -mindepth 1 -maxdepth 1 -type f -print0 2>/dev/null | LC_ALL=C sort -z)

        choice="$(whiptail --title "$title" \
            --menu "Konum: $cur_dir\nSeçmek istediğiniz dosyaya gelip Enter'a basın:" 22 78 12 \
            "${menu_items[@]}" 3>&1 1>&2 2>&3)" || return 1

        case "$choice" in
            UP)
                cur_dir="$(dirname -- "$cur_dir")"
                ;;
            MANUAL)
                default_file="$(_tui_latest_baseline)"
                manual_file="$(_tui_input "$title" "Dosya yolunu girin:" "${default_file:-$cur_dir/}")" || continue
                if [[ -n "$manual_file" ]]; then
                    TUI_SELECTED_PATH="$manual_file"
                    return 0
                fi
                ;;
            *)
                if [[ "$choice" =~ ^[0-9]+$ ]] && [[ "$choice" -ge 1 && "$choice" -le "${#items[@]}" ]]; then
                    local picked_idx=$((choice - 1))
                    if [[ "${item_types[$picked_idx]}" == "d" ]]; then
                        cur_dir="${items[$picked_idx]}"
                    else
                        TUI_SELECTED_PATH="${items[$picked_idx]}"
                        return 0
                    fi
                elif [[ -f "$choice" ]]; then
                    TUI_SELECTED_PATH="$choice"
                    return 0
                fi
                ;;
        esac
    done
}

# Dizin yapısını ve izinlerini salt-okunur ağaç görünümünde inceler.
_tui_action_tree() {
    local target_dir

    _tui_browse_dir "$TUI_TITLE - Dizin Ağacı İncele" "$PWD" || return 0
    target_dir="$TUI_SELECTED_PATH"
    [[ -z "$target_dir" ]] && return 0
    _tui_show_tree "$target_dir"
}

# 1) Dizin İzin Taraması
_tui_action_scan() {
    local target_dir
    local err_tmp
    local scan_rc=0

    _tui_browse_dir "$TUI_TITLE - Taranacak Dizini Seçin" "$PWD" || return 0
    target_dir="$TUI_SELECTED_PATH"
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

    _tui_browse_dir "$TUI_TITLE - İzin Düzeltilecek Dizini Seçin" "$PWD" || return 0
    target_dir="$TUI_SELECTED_PATH"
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

    _tui_browse_dir "$TUI_TITLE - Şablon Uygulanacak Dizini Seçin" "$PWD" || return 0
    target_dir="$TUI_SELECTED_PATH"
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

    _tui_browse_dir "$TUI_TITLE - SHA-256 Temel Çizgi Dizini Seçin" "$PWD" || return 0
    target_dir="$TUI_SELECTED_PATH"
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
    local start_base_dir
    local baseline_file
    local err_tmp
    local verify_rc=0

    _tui_browse_dir "$TUI_TITLE - Doğrulanacak Dizini Seçin" "$PWD" || return 0
    target_dir="$TUI_SELECTED_PATH"
    [[ -z "$target_dir" ]] && return 0

    start_base_dir="$PWD"
    if [[ -d "${BASELINE_DIR:-}" ]]; then
        start_base_dir="$BASELINE_DIR"
    fi

    _tui_browse_file "$TUI_TITLE - Temel Çizgi (.sha256) Dosyasını Seçin" "$start_base_dir" ".sha256" || return 0
    baseline_file="$TUI_SELECTED_PATH"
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

# 8) Zamanlanmış Tarama (Cron) Yönetimi
_tui_action_cron() {
    local sub_choice
    local target_dir
    local schedule
    local err_tmp
    local view_tmp
    local job

    sub_choice="$(whiptail --title "$TUI_TITLE - Zamanlanmış Tarama (Cron)" \
        --menu "Cron yönetim işlemini seçin:" 15 74 3 \
        "list"   "Kayıtlı FileGuard cron görevlerini listele" \
        "add"    "Yeni zamanlanmış tarama görevi ekle" \
        "remove" "Tüm FileGuard cron görevlerini kaldır" \
        3>&1 1>&2 2>&3)" || return 0

    case "$sub_choice" in
        list)
            err_tmp="$(_create_temp_file)" || return 1
            if ! cron_list_jobs 2>"$err_tmp"; then
                _tui_show_error_file "$TUI_TITLE - Cron Hatası" "$err_tmp" "Cron görevleri okunamadı."
                _remove_temp_file "$err_tmp"
                return 0
            fi
            _remove_temp_file "$err_tmp"

            if [[ "${#CRON_JOBS[@]}" -eq 0 ]]; then
                _tui_msg "$TUI_TITLE - Cron Görevleri" "Kayıtlı Pardus FileGuard cron görevi bulunamadı."
            else
                view_tmp="$(_create_temp_file)" || return 1
                {
                    printf 'Kayıtlı Pardus FileGuard Cron Görevleri (%d)\n' "${#CRON_JOBS[@]}"
                    printf '%s\n\n' "----------------------------------------"
                    for job in "${CRON_JOBS[@]}"; do
                        printf '  - %s\n' "$job"
                    done
                } > "$view_tmp"
                _tui_textbox "$TUI_TITLE - Cron Görevleri" "$view_tmp"
                _remove_temp_file "$view_tmp"
            fi
            ;;
        add)
            _tui_browse_dir "$TUI_TITLE - Otomatik Taranacak Dizini Seçin" "$PWD" || return 0
            target_dir="$TUI_SELECTED_PATH"
            [[ -z "$target_dir" ]] && return 0

            schedule="$(whiptail --title "$TUI_TITLE - Cron Zamanlama" \
                --menu "Tarama sıklığını seçin:" 15 74 3 \
                "hourly" "Saatlik (her saat başı: 0 * * * *)" \
                "daily"  "Günlük (her gece 03:00: 0 3 * * *)" \
                "weekly" "Haftalık (Pazar 03:00: 0 3 * * 0)" \
                3>&1 1>&2 2>&3)" || return 0

            err_tmp="$(_create_temp_file)" || return 1
            if cron_add_job "$target_dir" "$schedule" >"$err_tmp" 2>&1; then
                _tui_msg "$TUI_TITLE - Cron Eklendi" "Zamanlanmış tarama eklendi:\nDizin: $target_dir\nSıklık: $schedule"
            else
                _tui_show_error_file "$TUI_TITLE - Cron Hatası" "$err_tmp" "Cron görevi eklenemedi."
            fi
            _remove_temp_file "$err_tmp"
            ;;
        remove)
            if _tui_yesno "$TUI_TITLE - Cron Kaldırma Onayı" "Tüm Pardus FileGuard cron görevleri kaldırılsın mı?\n(Diğer cron görevlerinize dokunulmaz.)"; then
                err_tmp="$(_create_temp_file)" || return 1
                if cron_remove_jobs 2>"$err_tmp"; then
                    _tui_msg "$TUI_TITLE - Cron" "Pardus FileGuard cron görevleri kaldırıldı."
                else
                    _tui_show_error_file "$TUI_TITLE - Cron Hatası" "$err_tmp" "Cron görevleri kaldırılamadı."
                fi
                _remove_temp_file "$err_tmp"
            fi
            ;;
    esac
}

# Sahiplik Yönetimi (önce önizleme, onaylı uygulama)
_tui_action_chown() {
    local target_dir
    local owner_spec
    local err_tmp
    local chown_rc=0

    _tui_browse_dir "$TUI_TITLE - Sahipliği Düzenlenecek Dizini Seçin" "$PWD" || return 0
    target_dir="$TUI_SELECTED_PATH"
    [[ -z "$target_dir" ]] && return 0

    owner_spec="$(_tui_input "$TUI_TITLE - Hedef Sahip" "Yeni sahiplik bilgisini girin (ör. kullanici, kullanici:grup veya :grup):" "$(id -un):$(id -gn)")" || return 0
    [[ -z "$owner_spec" ]] && return 0

    err_tmp="$(_create_temp_file)" || return 1

    change_ownership "$target_dir" "$owner_spec" "dry-run" 2>"$err_tmp" || chown_rc=$?
    if [[ "$chown_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
        _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Sahiplik önizlemesi başarısız oldu."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    generate_permission_action_report "$target_dir" "Sahiplik değişikliği: $owner_spec" "dry-run" 2>>"$err_tmp" || true
    if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
        _tui_textbox "$TUI_TITLE - Sahiplik Önizlemesi" "$LAST_REPORT_FILE"
    fi

    if [[ "${#PERM_CHANGED_ITEMS[@]}" -eq 0 ]]; then
        _tui_msg "$TUI_TITLE - Bilgi" "Tüm dosya ve dizinler zaten '$owner_spec' sahipliğinde."
        _remove_temp_file "$err_tmp"
        return 0
    fi

    if _tui_yesno "$TUI_TITLE - Onay" "Toplam ${#PERM_CHANGED_ITEMS[@]} öğenin sahipliği '$owner_spec' olarak değiştirilsin mi?"; then
        chown_rc=0
        : > "$err_tmp"
        change_ownership "$target_dir" "$owner_spec" "apply" 2>"$err_tmp" || chown_rc=$?
        if [[ "$chown_rc" -eq "$SCAN_EXIT_ERROR" ]]; then
            _tui_show_error_file "$TUI_TITLE - Hata" "$err_tmp" "Sahiplik değişikliği başarısız oldu."
        else
            generate_permission_action_report "$target_dir" "Sahiplik değişikliği: $owner_spec" "apply" 2>>"$err_tmp" || true
            if [[ -n "${LAST_REPORT_FILE:-}" && -f "$LAST_REPORT_FILE" ]]; then
                _tui_textbox "$TUI_TITLE - Sahiplik Raporu" "$LAST_REPORT_FILE"
            fi
        fi
    else
        _tui_msg "$TUI_TITLE - İptal" "İşlem iptal edildi. Dosya sahipliklerinde değişiklik yapılmadı."
    fi

    _remove_temp_file "$err_tmp"
}

# Ana TUI döngüsü
tui_run() {
    local choice

    _tui_check_deps || return 1

    while true; do
        choice="$(whiptail --title "$TUI_TITLE - Terminal Arayüzü" \
            --menu "İlk kullanımda 'Güvenlik taraması' ile başlayın. Klasör seçerken gezgin içinden ağaç yapısını görebilirsiniz." 24 78 12 \
            "1"  "Güvenlik taraması (salt-okunur)" \
            "2"  "İzin sorunlarını düzelt (önizleme ve onay)" \
            "3"  "İzin şablonu uygula" \
            "4"  "Sahiplik değiştir (önizleme ve onay)" \
            "5"  "Bütünlük kaydı oluştur (SHA-256)" \
            "6"  "Bütünlüğü kayıtla karşılaştır" \
            "7"  "Raporları görüntüle" \
            "8"  "İşlem kayıtlarını görüntüle" \
            "9"  "Otomatik taramayı zamanla" \
            "10" "Dizin ağacını ve izinleri incele" \
            "11" "Başlangıç rehberi" \
            "0"  "Çıkış" \
            3>&1 1>&2 2>&3)" || break

        case "$choice" in
            1)  _tui_action_scan ;;
            2)  _tui_action_fix ;;
            3)  _tui_action_template ;;
            4)  _tui_action_chown ;;
            5)  _tui_action_baseline ;;
            6)  _tui_action_verify ;;
            7)  _tui_action_reports ;;
            8)  _tui_action_logs ;;
            9)  _tui_action_cron ;;
            10) _tui_action_tree ;;
            11) _tui_action_guide ;;
            0)  break ;;
        esac
    done

    return 0
}
