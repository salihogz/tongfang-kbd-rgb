# rgb — Monster Abra A5 V17.3 klavye RGB kontrolü

> **Note on language:** the rest of this README, the code comments and `docs/` are
> in Turkish. This section is in English on purpose — if you found this repo, you
> probably searched for your laptop model in English, and the only thing you need
> before reading further is whether this tool applies to your machine at all.

## Does this apply to my laptop?

This controls the RGB keyboard backlight of **Tongfang-built laptops** whose
backlight is driven through **ACPI/WMI/EC**, not USB. It was written on and is
verified against:

| | |
|---|---|
| Laptop | Monster Abra A5 V17.3 |
| DMI vendor / product | `MONSTER` / `ABRA A5 V17.3` |
| Barebone platform | Tongfang GM5TG0O |
| Kernel driver chain | `tuxedo_keyboard` + `clevo_wmi` (`tuxedo-drivers-dkms`) |
| Verified on | Arch / CachyOS, kernel 7.1.x, GNOME on Wayland |

The same barebone is resold under many brands (Monster, Schenker/XMG, TUXEDO,
Eluktronics, PC Specialist, Clevo/Tongfang whiteboxes...). **The brand on the lid
does not decide compatibility — the driver does.** Run this:

```bash
sudo modprobe clevo_wmi
ls /sys/class/leds/rgb:kbd_backlight
```

If that directory exists and contains `multi_intensity`, this tool works on your
machine, whatever the badge says. If it does not, nothing here will help you, and
the reason is almost certainly that your backlight is a different device class —
see "When you do *not* need this" below.

### Distributions

Developed and tested on **Arch/CachyOS**. `install.sh` is written to work on any
**systemd-based** distribution (it needs `systemctl`, `udevadm`, `modprobe`) and its
missing-dependency hints are chosen from `/etc/os-release` for Arch, Debian/Ubuntu,
Fedora/RHEL and openSUSE families. Everything below the driver is plain bash,
udev and systemd, so the distribution only matters for two things — getting the
kernel driver, and (optionally) the GUI libraries:

| Family | Driver (`clevo_wmi`) | GUI packages |
|---|---|---|
| Arch / CachyOS / Manjaro | `tuxedo-drivers-dkms` (AUR) | `python-gobject python-cairo gtk4 libadwaita` |
| Debian / Ubuntu / Mint | `tuxedo-drivers` from the TUXEDO repository, or build from source | `python3-gi python3-gi-cairo python3-cairo gir1.2-gtk-4.0 gir1.2-adw-1` |
| Fedora / RHEL | `tuxedo-drivers` from the TUXEDO repository, or build from source | `python3-gobject python3-cairo gtk4 libadwaita` |
| openSUSE | `tuxedo-drivers` from the TUXEDO repository, or build from source | `python3-gobject python3-gobject-cairo typelib-1_0-Gtk-4_0 typelib-1_0-Adw-1` |

The driver is out-of-tree (it is **not** in the mainline kernel), so you also need
your kernel headers for DKMS. Sources, build instructions and per-distribution
packages: <https://github.com/tuxedocomputers/tuxedo-drivers>. Only Arch/CachyOS
has been run end to end by the author; reports from other distributions are welcome.

**GUI requirement:** libadwaita **1.5 or newer** (GTK 4.14+) — i.e. Ubuntu 24.04+,
Debian 13+, Fedora 40+, openSUSE Tumbleweed or current Arch. On older releases
(Debian 12, Ubuntu 22.04, RHEL 9, Leap 15.6) `rgb-gui` exits with a clear message;
the `rgb` CLI has no such requirement and works everywhere.

**Not supported:** non-systemd systems (Alpine, Void, Artix/Devuan with OpenRC or
runit). The `rgb` CLI itself still works there by hand, but boot/resume colour
restore relies on systemd units and the install script will not run.

## Quick start

```bash
git clone https://github.com/salihogz/tongfang-kbd-rgb.git && cd tongfang-kbd-rgb
sudo ./install.sh          # checks dependencies first, safe to run again

rgb orange                 # named color, '#ff7b1e' or 255 120 30
rgb brightness 60
rgb save gaming            # then: rgb load gaming
rgb-gui                    # optional GTK4 app
```

The color is restored after boot and resume. `rgb help` lists every command; output
is in English unless your system locale is Turkish. The installer's own messages are
in Turkish. To remove: `sudo ./uninstall.sh` (`--purge` also deletes saved profiles).

## When you need this

Symptoms this tool exists to fix, in the order people usually hit them:

1. **The keyboard is stuck on white.** The driver's power-on default is
   `255 255 255` and *nothing in the stack remembers a colour* — not the kernel,
   not systemd, not UPower. GNOME's keyboard slider only dims that white.
2. **Colour resets on every boot or after suspend.** Same root cause. Brightness is
   persisted by `systemd-backlight`; colour is persisted by nobody. This tool owns
   colour persistence (`/var/lib/rgb/color` + a systemd unit for boot and resume).
3. **OpenRGB does not see the keyboard.** It is not a USB HID device, so there is
   nothing on the USB bus to find. Wrong layer.
4. **`/sys/class/leds/rgb:kbd_backlight` does not exist at all**, even though
   `tuxedo-drivers-dkms` is installed and `tuxedo_keyboard` is loaded. This is the
   single most common failure and the fix is one line: `modprobe clevo_wmi`.
   `tuxedo_keyboard` alone binds to no WMI interface, so the LED is never created.
   **A loaded module does not mean the device is claimed.**
5. **You want colour control without root**, and without a GUI running in the
   background. A udev rule hands the two LED attributes to the `video` group; after
   install, nothing here ever asks for `sudo`.

There is also an optional GTK4/libadwaita GUI, but the CLI is the product — the GUI
just shells out to it so that every rule lives in exactly one place.

## When you do *not* need this

- Your keyboard **is** a USB HID device (most ITE/SteelSeries/Razer/Asus units) —
  use OpenRGB, it is a better tool for that job.
- You want **per-key** RGB. This hardware exposes three zones over EC but the kernel
  driver presents one multicolor LED, and this tool deliberately stays on the kernel
  API. Per-key would mean writing EC registers directly, which is explicitly
  out of scope (see `docs/ARCHITECTURE.md` §2 for why).
- You only want to change **brightness**. Your desktop already does that, correctly,
  via UPower. This tool exists for *colour*.

Full hardware and driver analysis, including the dead ends that were tried and
rejected: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

---

Tongfang GM5TG0O tabanlı laptopların (Monster Abra A5 V17.3 ve akrabaları) klavye RGB
aydınlatmasını Linux'ta kontrol eden küçük bir CLI — ve isteğe bağlı bir GTK4 arayüzü.
CLI paket bağımlılığı istemez: bash, udev, systemd. (Çalışırken yalnızca coreutils'ten
`sort`/`mkdir`/`chmod`/`rm`/`sleep`/`cat`/`tee` ve — varsa — glib'in `gdbus`'ını kullanır.
`gdbus` yoksa parlaklık sysfs'e yazılarak ayarlanır, sadece GNOME kaydırıcısı senkron kalmaz.)

Kernel'in `/sys/class/leds/rgb:kbd_backlight` arayüzünü kullanır; ACPI/EC register'larına
doğrudan dokunmaz.

## Gereksinimler

- TUXEDO sürücüleri kurulu olmalı: Arch'ta `tuxedo-drivers-dkms` (AUR), diğer dağıtımlarda
  `tuxedo-drivers` (paketler ve kaynak: <https://github.com/tuxedocomputers/tuxedo-drivers>;
  DKMS için çekirdek başlıkları da gerekir). Dağıtıma göre tablo yukarıdaki İngilizce
  bölümde (*Distributions*).
- systemd tabanlı bir dağıtım (`systemctl`, `udevadm`)
- `clevo_wmi` modülü yüklenebilmeli — **RGB'nin görünmemesinin bir numaralı sebebi budur**
- Kullanıcı `video` grubunda olmalı (kurulum kontrol eder)

`sudo ./install.sh` daha ilk adımda bunları tek tek kontrol eder ve eksik olanı
paket adıyla söyler. Ayrım şu: zorunlu olanlardan biri eksikse kurulum **hiçbir
dosyaya dokunmadan** durur, isteğe bağlı olanlar yalnızca uyarı üretir.

| Bağımlılık | Paket | Eksikse |
|---|---|---|
| `install`, `getent`, `grep`, `modprobe`, `systemctl`, `udevadm` | `coreutils` `glibc` `grep` `kmod` `systemd` | **kurulum durur** |
| `gdbus` | `glib2` | parlaklık UPower yerine sysfs'e yazılır, GNOME kaydırıcısı gerçeklikten kopar |
| PyGObject, pycairo, GTK 4, libadwaita | Arch adları: `python-gobject` `python-cairo` `gtk4` `libadwaita` (diğer dağıtımlar için yukarıdaki tablo; `install.sh` doğru satırı kendisi yazar) | arayüz (`rgb-gui`) açılmaz — CLI tam çalışır |
| `runuser` | `util-linux` | kurulum sonrası kendi kendine test atlanır |
| `update-desktop-database` | `desktop-file-utils` | menü girdisi bir sonraki oturuma kadar görünmeyebilir |

## Kurulum

```bash
git clone https://github.com/salihogz/tongfang-kbd-rgb.git && cd tongfang-kbd-rgb
sudo ./install.sh
```

Kurulum şunları yapar:

| Yol | Ne |
|---|---|
| `/usr/local/bin/rgb` | CLI |
| `/usr/local/bin/rgb-gui` | GTK4 arayüzü |
| `/usr/local/share/applications/dev.salih.RgbKbd.desktop` | uygulama menüsünde "Klavye RGB" / "Keyboard RGB" |
| `/etc/udev/rules.d/99-z-rgb-kbd-backlight.rules` | sudo'suz erişim + boot tetikleyici |
| `/etc/systemd/system/rgb-restore.service` | boot'ta rengi geri yükler |
| `/etc/systemd/system/rgb-resume.service` | uykudan uyanınca rengi geri yükler |
| `/var/lib/rgb/` | kayıtlı renk ve profiller |
| `/usr/local/share/doc/rgb/README.md` | bu dosya (ünitelerin `Documentation=` hedefi) |
| `/etc/modules-load.d/clevo_wmi.conf` | `clevo_wmi` her boot'ta yüklensin |

Kaldırmak için `sudo ./uninstall.sh` (profilleri de silmek için `--purge`).
`--purge` bile `~/.config/rgb`'ye dokunmaz: dil ve tema senin tercihin, makinenin
durumu değil. Onu istiyorsan elle sil — yoksa yeniden kurunca arayüz eski dilde açılır.

## Kullanım

### Renk

```bash
rgb red                 # adlandırılmış renk
rgb 255 120 30          # ham RGB (0-255)
rgb '#ff7b1e'           # hex — '#' olmadan da olur: rgb ff7b1e
rgb '#f70'              # kısa hex — burada '#' zorunlu
rgb random              # rastgele canlı renk
rgb list                # tüm renk adları + profiller
```

Lamba sönükken renk verirsen **otomatik açılır**. (Aksi halde komut çalışır ama hiçbir
şey olmaz — `brightness=0` iken renk görünmez.)

İki istisna: `rgb 0 0 0` açmaz (siyahta görünecek renk zaten yok, lambayı açmak
GNOME kaydırıcısını sönük bir klavyede %100'e taşırdı) ve `RGB_NO_SAVE=1` ile
çalışan önizleme adımları açmaz (yarıda bırakılan bir sürükleme parlaklığı kalıcı
değiştirmesin diye).

### Parlaklık

```bash
rgb on / rgb off
rgb brightness 60       # yüzde
rgb brightness max      # min de var
rgb brightness +10      # göreli
```

Parlaklık UPower D-Bus üzerinden ayarlanır, yani **GNOME'un sağ üstteki klavye
kaydırıcısı senkronda kalır.** İki yönlü de çalışır: GNOME'dan kısarsan `rgb status`
doğru değeri gösterir.

(UPower yolu yalnızca varsayılan LED'de ve `gdbus` kuruluysa kullanılır; ikisi de
yoksa `rgb` doğrudan sysfs'e yazar. Parlaklık yine değişir, sadece GNOME'un
kaydırıcısı bir sonraki okumaya kadar eski değeri gösterir.)

### Profiller

```bash
rgb save gaming         # mevcut renk + parlaklığı kaydet
rgb load gaming
rgb delete gaming
```

### Durum

```bash
rgb                     # rgb status ile aynı
rgb status --json       # makine okunur: renk, parlaklık, kanal sırası, profiller,
                        #                sürüm, etkin dil
rgb help                # tüm komutlar
rgb --version           # -V de olur
rgb restore             # /var/lib/rgb/color'daki rengi tekrar uygula
rgb restore --wait      # LED belirene kadar bekle (systemd üniteleri bunu kullanır)
```

Kısaltmalar: `ls` = `list`, `bri` = `brightness`, `rm` = `delete`.

```
LED         : /sys/class/leds/rgb:kbd_backlight
renk        : 255 120 30   #ff781e
parlaklık   : %100  (255/255)
kanal sırası: red green blue
modüller    : clevo_wmi tuxedo_keyboard
kayıtlı renk: 255 120 30  (/var/lib/rgb/color)
```

Sistem dili Türkçe olmayan bir makinede aynı çıktı İngilizce basılır (bkz.
[Dil ve tema](#dil-ve-tema)). `--json` çıktısı dilden bağımsızdır — alan adları
her zaman İngilizce, arayüz onu ayrıştırıyor.

## Arayüz

Uygulama menüsünde **Klavye RGB** (İngilizce oturumda **Keyboard RGB**),
terminalden `rgb-gui`.

![Klavye RGB arayüzü — ton/doygunluk çarkı, ton çubuğu, lamba parlaklığı, hazır renkler ve profiller](docs/screenshot.png)

- **Çark** tonu ve doygunluğu seçer. Yanındaki **ton çubuğu** o rengin açık/koyu
  tonunu verir: tam ortası çarkın seçtiği renk, yukarısı beyaza doğru (daha soluk),
  aşağısı siyaha doğru (daha koyu). Alttaki **lamba parlaklığı** ise donanım
  parlaklığı (`brightness`) — GNOME'un klavye kaydırıcısıyla aynı şey, iki yönlü
  senkron. Çubuk parlaklığa dokunmaz; parlaklığın yapamadığını yapar
  (`255 128 128` gibi soluk bir kırmızıyı hiçbir parlaklık ayarı üretemez).
- Çarkı sürüklerken klavye canlı takip eder. Ara adımlar diske yazılmaz; kalıcı kayıt
  yalnızca fareyi bıraktığında olur.
- Fare şart değil: Tab ile çarka ya da ton çubuğuna geç, ok tuşlarıyla ayarla
  (Shift ile büyük adım). Çarkta sol/sağ ton, yukarı/aşağı doygunluk. Çark, ton
  çubuğu, parlaklık kaydırıcısı ve giriş kutuları ekran okuyucuya adlarını bildirir.
- Arayüz sysfs'e kendisi yazmaz, her eylemde `rgb` komutunu çalıştırır. Bu yüzden
  CLI'daki doğrulama ve kurallar arayüzde de aynen geçerlidir.
- Sağ üstteki **☰** menüsünde dil ve tema var — bkz. [Dil ve tema](#dil-ve-tema).

Arayüzün kullandığı iki CLI özelliği:

```bash
rgb status --json         # durum + profiller, tek satır JSON
RGB_NO_SAVE=1 rgb 255 0 0 # uygula ama /var/lib/rgb/color'a yazma (canlı önizleme)
```

## Dil ve tema

Araç İngilizce ve Türkçe konuşuyor. Varsayılan **sistem diline** bakar: locale
Türkçe ise Türkçe, değilse İngilizce. Yani senin makinende hiçbir şey değişmez,
depoyu GitHub'dan indiren biri İngilizce görür.

Arayüzde: **☰ menü → Tercihler**.

| Ayar | Seçenekler |
|---|---|
| Arayüz dili | Sistem dili / English / Türkçe |
| Tema | Sistem varsayılanı / Açık / Koyu |

Tema yalnızca bu pencereyi etkiler, sistemin geri kalanına dokunmaz.

Her iki ayar da `~/.config/rgb/config` dosyasında tutulur ve **komut satırıyla
ortaktır** — arayüzden dili değiştirmek terminaldeki `rgb` çıktısını da değiştirir:

```ini
lang=tr        # en | tr | auto (sistem dilini izle)
theme=dark     # system | light | dark  (yalnızca arayüz okur)
```

Dosyayı elle de düzenleyebilirsin. Tek seferlik ezmek için:

```bash
RGB_LANG=en rgb status
```

`RGB_LANG` ayarlıyken arayüzdeki dil seçimi devre dışı kalır ve sebebini söyler —
aksi halde seçimi kaydedip hiçbir şeyin değişmediğini görürdün.

Uygulama menüsündeki girdinin adı (`Klavye RGB` / `Keyboard RGB`) buna dahil
değildir: onu masaüstü çiziyor ve yalnızca oturumun locale'ine bakıyor.

## Kalıcılık nasıl çalışıyor

Ayarladığın **renk** `/var/lib/rgb/color` dosyasına yazılır ve boot'ta
`rgb-restore.service` tarafından geri yüklenir. Bu olmadan klavye her açılışta beyaza
döner — sürücünün varsayılanı `255 255 255` ve kernel rengi saklamaz.

**Parlaklık** zaten `systemd-backlight` tarafından saklanıyor, ona karışmıyoruz.

## Sorun giderme

**`/sys/class/leds` altında `rgb:kbd_backlight` yok**

```bash
lsmod | grep clevo_wmi        # boşsa sorun bu
sudo modprobe clevo_wmi
sudo dmesg | grep clevo_wmi   # "interface initialized" görmelisin
```

`tuxedo_keyboard`'ın yüklü olması yeterli değildir — `clevo_wmi` yüklenmeden LED oluşmaz.

**Renk yazıyorum ama bir şey olmuyor**

`rgb status` çıktısında parlaklığa bak. `%0` ise lamba sönüktür. `rgb` komutu bunu
otomatik açar; elle `echo` ile yazıyorsan açmaz.

**İzin hatası**

```bash
id -nG | grep video           # boşsa: sudo usermod -aG video $USER, sonra yeniden giriş
sudo udevadm trigger --subsystem-match=leds --action=change
```

**GNOME'un parlaklık kaydırıcısı klavyeyle senkron değil**

```bash
gdbus call --system --dest org.freedesktop.UPower \
  --object-path /org/freedesktop/UPower/KbdBacklight \
  --method org.freedesktop.UPower.KbdBacklight.GetBrightness
```

Hata veriyorsa UPower servisi çalışmıyor demektir (`systemctl status upower`) — bu
durumda `rgb brightness` sysfs'e doğrudan yazmaya düşer, GNOME kaydırıcısı bunu
görmez. GNOME dışında bir masaüstü (KDE, Sway, ...) kullanıyorsan zaten UPower'ın
klavye kaydırıcı entegrasyonu yok; `rgb brightness` yine çalışır, sadece senkron
edilecek bir kaydırıcı yoktur.

**Boot ya da uyanma sonrası renk eskisine dönüyor**

```bash
systemctl status rgb-restore.service    # boot
systemctl status rgb-resume.service     # uyku sonrası
journalctl -u rgb-restore.service -u rgb-resume.service -b
```

`inactive`/`disabled` görüyorsan `sudo ./install.sh`'ı tekrar çalıştır (idempotent).
Journal'da hata yoksa ve renk yine de eskiyse `rgb status` ile `/var/lib/rgb/color`
içindeki değerin beklediğinle aynı olduğunu doğrula — servis dosyadakini doğru
yazıyor, dosyadaki yanlışsa sorun kayıt anında (`rgb <renk>` çalıştığında).

**Arayüz açılmıyor ya da "JSON döndürmedi" hatası veriyor**

`gui/rgb-gui`, `bin/rgb`'yi `PATH` üzerinden çağırıyor. En sık sebep ikisinin
senkron olmaması: kaynak dosyada değişiklik yapıp kurulumu tazelemeden (`sudo
./install.sh`) denemek, `/usr/local/bin/rgb`'yi eski bırakır. `rgb status --json`
komutunu elle çalıştırıp geçerli JSON döndüğünü doğrula.

Detaylı donanım/sürücü analizi için: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)

## Lisans

[MIT](LICENSE).
