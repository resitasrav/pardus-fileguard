# Pardus FileGuard

**Pardus FileGuard**, Pardus Linux dağıtımı için geliştirilmiş, saf Bash tabanlı modüler bir **dosya izinleri ve bütünlük denetim aracıdır**.

Bursa Teknik Üniversitesi **BLM0365 — Linux Araçları ve Kabuk Programlama** dersi kapsamında bireysel proje olarak geliştirilmiştir.

---

## Temel Özellikler

- **Dosya İzinleri Denetimi (`--scan`)**
  - Herkese yazılabilir normal dosyaların tespiti (`-perm -0002`)
  - Geçerli kullanıcıya veya gruba sahip olmayan dosyaların tespiti (`-nouser -o -nogroup`)
  - Çalıştırılabilir betiklerin tespiti (yalnızca `.sh` uzantısına güvenmeden yürütme biti, shebang `^#![[:space:]]*/` ve ikili olmayan metin kontrolü ile)
  - Tek geçişli `find -H` taraması, boşluk/özel karakter ve sembolik bağlantı güvenliği
- **Kontrollü İzin Düzeltme ve Güvenli Şablonlar (`--fix`, `--template`)**
  - Herkese yazılabilir dosyalardan yalnızca diğerlerinin yazma bitini (`o-w`) kaldırma
  - Üç hazır güvenli izin şablonu:
    - `strict` → Dizin: `700`, Normal dosya: `600`, Betik: `700`
    - `standard` → Dizin: `755`, Normal dosya: `644`, Betik: `755`
    - `shared` → Dizin: `750`, Normal dosya: `640`, Betik: `750`
  - **Varsayılan olarak önizleme (`--dry-run`)** kipinde çalışır; gerçek değişiklik için `--apply` (veya TUI/GUI onayı) gerekir
  - Kritik sistem dizinlerinde (`/`, `/etc`, `/usr`, `/bin`, `/var` vb.) otomatik güvenlik engeli
- **SHA-256 Dosya Bütünlük Denetimi (`--baseline`, `--verify`)**
  - Hedef dizindeki dosyalar için zaman damgalı SHA-256 temel çizgisi (`.sha256`) oluşturma
  - Değiştirilen, silinen ve yeni eklenen dosyaları Bash ilişkisel dizileriyle hızlı biçimde tespit etme
- **Üç Ortak Arayüz (Aynı Bash Çekirdeği)**
  - **CLI:** Komut satırı parametreleri (`interfaces/cli.sh`)
  - **TUI:** `whiptail` tabanlı etkileşimli terminal menüsü (`interfaces/tui.sh`)
  - **GUI:** `zenity` tabanlı masaüstü grafik arayüzü (`interfaces/gui.sh`)
- **Zamanlanmış Tarama — Cron Desteği (`--cron`)**
  - `hourly`, `daily`, `weekly` veya özel 5 alanlı cron ifadesiyle otomatik tarama ekleme, listeleme ve yalnızca FileGuard görevlerini kaldırma (`# PARDUS-FILEGUARD` etiketiyle)
- **Güvenli Raporlama, Loglama ve Yapılandırma**
  - `umask 077` ile `700` dizin ve `600` dosya izinleri, aynı saniyede çakışmayan atomik rapor dosyaları
  - Raporlarda sayısal `UID/GID` bilgisi (`%U(%u):%G(%g)`)
  - Komut çalıştırmadan güvenli okunan yapılandırma dosyası (`config/settings.conf`)

---

## Proje Yapısı

```text
pardus-fileguard/
├── main.sh                 # Ana giriş noktası ve yapılandırma yükleyici
├── README.md               # Proje dokümantasyonu
├── config/
│   └── settings.conf       # Kullanıcı yapılandırma ayarları
├── core/
│   ├── permissions.sh      # İzin analizi, --fix ve güvenli izin şablonları
│   ├── integrity.sh        # SHA-256 temel çizgi ve bütünlük doğrulama
│   ├── reporter.sh         # Zaman damgalı rapor oluşturma
│   ├── logger.sh           # Tarih/saat damgalı loglama
│   └── cron.sh             # Crontab yönetim modülü
├── interfaces/
│   ├── cli.sh              # Komut satırı arayüzü (CLI)
│   ├── tui.sh              # whiptail terminal arayüzü (TUI)
│   └── gui.sh              # zenity grafik arayüzü (GUI)
├── logs/                   # İşlem logları (Git dışı)
├── reports/                # Tarama raporları ve SHA-256 temel çizgileri (Git dışı)
├── screenshots/            # Arayüz ekran görüntüleri
└── tests/
    ├── run_tests.sh        # İzole otomatik test paketi
    └── sample_files/       # Güvenli test dosyaları
```

---

## Gereksinimler ve Kurulum (Pardus Linux)

Temel GNU araçları (`bash`, `find`, `stat`, `grep`, `sha256sum`) Pardus üzerinde hazır gelir. Arayüzler, cron ve statik analiz için:

```bash
sudo apt update
sudo apt install -y whiptail zenity cron shellcheck
```

Projeyi indirme ve çalıştırma izni:

```bash
git clone https://github.com/resitasrav/pardus-fileguard.git
cd pardus-fileguard
chmod +x main.sh tests/run_tests.sh
```

---

## Kullanım

### Yardım Menüsü
```bash
./main.sh --help
```

### 1. Dosya İzin Taraması (Salt-Okunur)
```bash
./main.sh --scan tests/sample_files
```

### 2. Herkese Yazılabilir Dosyaları Düzeltme
```bash
# Önizleme (hiçbir izin değişmez)
./main.sh --fix /hedef/dizin

# Değişikliği uygula (chmod o-w)
./main.sh --fix /hedef/dizin --apply
```

### 3. Güvenli İzin Şablonu Uygulama
```bash
# Önizleme (strict | standard | shared)
./main.sh --template /hedef/dizin strict

# Şablonu uygula
./main.sh --template /hedef/dizin strict --apply
```

### 4. SHA-256 Dosya Bütünlük Denetimi
```bash
# Temel çizgi (parmak izi) oluştur
./main.sh --baseline /hedef/dizin

# Temel çizgi ile doğrula
./main.sh --verify /hedef/dizin reports/baselines/baseline_YYYYMMDD_HHMMSS.sha256
```

### 5. Zamanlanmış Tarama (Cron)
```bash
# Kayıtlı FileGuard cron görevlerini listele
./main.sh --cron list

# Günlük tarama ekle (hourly | daily | weekly veya "0 3 * * *")
./main.sh --cron add /hedef/dizin daily

# Yalnızca FileGuard cron görevlerini kaldır
./main.sh --cron remove
```

### 6. Terminal (TUI) ve Grafik (GUI) Arayüzleri
```bash
# whiptail terminal arayüzü
./main.sh --tui

# zenity grafik arayüzü (masaüstü oturumunda)
./main.sh --gui
```

---

## Çıkış Kodları

| Kod | Anlamı |
|---|---|
| `0` | İşlem eksiksiz ve hatasız tamamlandı (bütünlük doğrulamada tüm dosyalar sağlam) |
| `1` | Hata (geçersiz/eksik argüman, olmayan dizin, sistem dizini engeli, bozuk dosya) |
| `2` | Kısmi tamamlandı (bazı alt dizin veya dosyalara erişim/değiştirme izni yoktu) |
| `3` | Bütünlük değişikliği tespit edildi (`--verify` sırasında değişen, silinen veya eklenen dosya var) |

---

## Yapılandırma (`config/settings.conf`)

Ayarlar `KEY="DEGER"` biçiminde saklanır ve öncelik sırası **Ortam Değişkeni > `config/settings.conf` > Varsayılan** şeklindedir:

- `DEFAULT_LOG_DIR`, `DEFAULT_REPORT_DIR`, `DEFAULT_BASELINE_DIR`: Çıktı dizinleri
- `SCRIPT_EXTENSIONS`: Çalıştırılabilir betik uzantıları (`sh bash zsh ksh dash py pl rb awk php`)
- `BASELINE_PREFIX`: SHA-256 temel çizgi dosya öneki (`baseline`)
- `DEFAULT_TEMPLATE`: Varsayılan izin şablonu (`standard`)
- `DEFAULT_CRON_SCHEDULE`: Varsayılan cron zamanlaması (`daily`)

---

## Test ve Kod Kalitesi Doğrulama

Tüm testler izole geçici dizinlerde çalışır; gerçek `logs/`, `reports/` klasörlerine, kullanıcı `crontab`'ına ve sistem dosyalarına dokunmaz:

```bash
# Sözdizimi kontrolü
bash -n main.sh core/*.sh interfaces/*.sh tests/run_tests.sh

# Statik analiz (ShellCheck)
shellcheck -x main.sh core/*.sh interfaces/*.sh tests/run_tests.sh

# Otomatik test paketi (normal kullanıcı ile çalıştırın)
./tests/run_tests.sh
```

---

## Ekran Görüntüleri

Pardus üzerinde alınan CLI, TUI (`whiptail`) ve GUI (`zenity`) ekran görüntüleri `screenshots/` dizininde saklanır.
