# Mimari — Monster Abra A5 V17.3 klavye RGB kontrolü

Bu dosya donanımın nasıl çalıştığının ve aracın neden bu şekilde tasarlandığının
tek doğruluk kaynağıdır. Yeni mimari gerekçeler `CLAUDE.md`'ye değil buraya yazılır.

## 1. Donanım

| | |
|---|---|
| Laptop | Monster Abra A5 V17.3 |
| Anakart | ABRA A5 V17.3 |
| Platform | Tongfang GM5TG0O |
| OS | Arch Linux / CachyOS, kernel 7.1.6-1-cachyos |
| Masaüstü | GNOME, Wayland |

Klavye RGB denetleyicisi **USB HID cihazı değil**. `lsusb` çıktısında beklenen ITE
denetleyicisi görünmez. Kontrol ACPI / WMI / Embedded Controller üzerinden yapılır.
OpenRGB'nin cihazı bulamamasının ve `qc71_laptop` modülünün `No such device` vermesinin
sebebi budur — ikisi de yanlış katmana bakıyor.

## 2. Kontrol zinciri

```
userspace  (bin/rgb)
   |
/sys/class/leds/rgb:kbd_backlight   multi_intensity + brightness
   |
Linux multicolor LED subsystem      (led_class_multicolor)
   |
tuxedo_keyboard                     platform sürücüsü, LED'i o oluşturur
   |
clevo_wmi                           WMI arayüzü — ZİNCİRİN KOPTUĞU YER
   |
WMI / ACPI                          GUID ABBC0F6B / ABBC0F6D
   |
DSDT: WMBB -> Arg1=0x0E -> CC20 -> PK0E
   |
Embedded Controller                 KLCR/KLCG/KLCB, KMC*, KRC* (sol/orta/sağ bölge)
   |
RGB klavye
```

### Kritik nokta: clevo_wmi

`tuxedo-drivers-dkms` kurulu ve `tuxedo_keyboard` yüklü olduğu halde
`/sys/class/leds` altında RGB LED **görünmez**, çünkü `tuxedo_keyboard` tek başına
hiçbir WMI arayüzüne bağlanmaz. Eksik parça:

```bash
sudo modprobe clevo_wmi     # -> dmesg: "clevo_wmi: interface initialized"
```

Bundan sonra `rgb:kbd_backlight` belirir. Kalıcılık `/etc/modules-load.d/clevo_wmi.conf`
ile sağlanır; `install.sh` bunu garanti eder.

Genel ders: **modülün yüklü olması cihazı sahiplendiği anlamına gelmez.** Benzer bir
Tongfang/Clevo/TUXEDO cihazında LED yoksa `tuxedo_keyboard`'a değil `clevo_wmi`'ye bak.

### Doğrudan EC'ye yazmıyoruz — bilerek

DSDT'de EC register'ları (`0xFE0B0300` bölgesi, `KLCR`/`KLCG`/`KLCB` ...) bulundu ve
istenirse oradan yazılabilir. **Yapmıyoruz.** Kernel sürücüsü WMI/ACPI/EC işini zaten
doğru sırayla yapıyor; userspace'ten EC'ye girmek firmware uyumsuzluğu ve donanım riski
demek. Bu araç yalnızca sysfs LED API'sini kullanır.

## 3. sysfs arayüzü

```
/sys/class/leds/rgb:kbd_backlight/
├── brightness        0-255, yazılabilir
├── max_brightness    255
├── multi_index       "red green blue"   <- sıra okunur, varsayılmaz
├── multi_intensity   "R G B", her biri 0-255
└── trigger
```

`multi_index` sırası bu donanımda `red green blue` ama araç onu **okur**; sürücü
sırayı değiştirirse renkler yer değiştirmesin diye (`order_channels` / `read_color`).

### En sinsi tuzak

`brightness == 0` iken `multi_intensity`'ye yazmak **hiçbir görünür etki yaratmaz.**
Araştırma sırasında bu, "renk çalışmıyor" sanılmasına yol açtı; oysa renk yazılmıştı,
lamba sönüktü. Bu yüzden `apply_color` lamba sönükse otomatik olarak açar.

İki istisnası var, ikisi de sonradan eklendi ve `tests/run.sh` ile korunuyor:

| Durum | Neden açmıyoruz |
|---|---|
| renk `0 0 0` | Siyahta görünecek renk yok; açmak yalnızca `brightness`'ı 255'e çekip GNOME kaydırıcısını sönük bir klavyede %100'e taşıyordu (§4'teki senkronu koparan tam olarak buydu) |
| `RGB_NO_SAVE=1` | Önizleme hiçbir şeyi kalıcı kılmamalı; açma kararı sürüklemeyi bırakma anındaki çağrının (§7) |

## 4. Kim neyin sahibi — parlaklık vs renk

Bu, tasarımın en önemli kararı.

| Değer | Kalıcı mı | Sahibi |
|---|---|---|
| `brightness` | ✅ | GNOME (`gsd-power`) + `systemd-backlight@leds:rgb:kbd_backlight.service` |
| `multi_intensity` | ❌ | **hiç kimse** — bu aracın var oluş sebebi |

**GNOME'daki klavye kaydırıcısı** (sağ üst hızlı ayarlar) `gsd-power` tarafından
UPower'ın D-Bus arayüzünden geliyor:

```
org.freedesktop.UPower.KbdBacklight  @  /org/freedesktop/UPower/KbdBacklight
    GetBrightness / SetBrightness / GetMaxBrightness
```

UPower tek bir klavye aydınlatması sunuyor ve `GetMaxBrightness` 255 dönüyor —
`rgb:kbd_backlight/max_brightness` ile aynı, yani konuştuğumuz LED bizimki.
(`NativePath` özelliği bu sürümde boş dönüyor, kimliği oradan doğrulayamıyoruz.)

UPower'ın **renk kavramı yok.** Klavyenin beyaz yanmasının sebebi budur: sürücünün her
modül yüklenişindeki varsayılanı `255 255 255` ve kimse rengi geri yüklemiyor. GNOME
kaydırıcısı sadece o beyazın parlaklığını değiştiriyor.

Bunun iki sonucu var:

1. **Parlaklığa sysfs'ten değil UPower'dan dokunuruz.** `SetBrightness` root
   gerektirmiyor (test edildi) ve GNOME kaydırıcısını senkronda tutuyor. Sysfs'e
   doğrudan yazmak kaydırıcıyı gerçekliğin dışında bırakırdı. Fallback olarak sysfs
   yazımı duruyor (UPower yoksa / farklı LED'de).
2. **Renk kalıcılığı bize ait.** `/var/lib/rgb/color` + `rgb-restore.service`.
   `rgb restore` parlaklığa dokunmaz — `systemd-backlight`'ın işine karışmamak için.

## 5. Root'suz erişim

`udev/99-z-rgb-kbd-backlight.rules` `brightness` ve `multi_intensity` dosyalarını
`video` grubuna devreder (0664). Kullanıcı zaten `video` grubunda olduğu için `rgb`
komutu hiç `sudo` istemez. Kural henüz uygulanmamışsa `write_attr` sudo'ya düşer, ama
bu bir hata durumu — normal akış root'suz.

### Neden dosya adında `-z-` var

udev kuralları sözlük sırasında işleniyor ve `tuxedo-drivers` şunu kuruyor:

```
/usr/lib/udev/rules.d/99-tuxedo-fix-systemd-led-bootdelay.rules
    SUBSYSTEM=="leds", KERNEL=="*kbd_backlight*", TAG-="systemd"
    SUBSYSTEM=="leds", KERNEL=="*kbd_backlight",  TAG+="systemd"
```

`99-rgb-...` adıyla biz `99-tuxedo-...`'dan önce geliyorduk: koyduğumuz
`TAG+="systemd"` ilk satırda siliniyor, yalnızca ikinci satır tesadüfen geri
ekliyordu. O kuralın deseni değişse `rgb-restore.service` boot'ta sessizce hiç
tetiklenmezdi. `-z-` ile en sona geçiyoruz — doğruluğumuz artık başka bir paketin
kuralına bağlı değil.

### Boot yarışı: iki katman

Aynı kural LED belirdiğinde `rgb-restore.service`'i `SYSTEMD_WANTS` ile tetikler.
Bu tek başına yeterli değil: ünite `multi-user.target` ile de etkin, yani LED henüz
yokken de çalışabiliyor. İkinci katman `rgb restore --wait` — LED düğümünü 20 × 0.5 sn
bekliyor. Birinci katman doğru anı yakalar, ikincisi yanlış anda çalışırsa kurtarır.

## 6. Denenmiş ve elenmiş yollar

| Yöntem | Sonuç |
|---|---|
| OpenRGB | Cihazı görmüyor — USB HID değil |
| `qc71_laptop` | `No such device` — cihaz kimliği eşleşmiyor |
| Sadece `tuxedo_keyboard` | LED oluşmuyor, `clevo_wmi` şart |
| `tuxedo_keyboard mode=0` | `unknown parameter 'mode' ignored` — bu sürümde yok |
| WMI GUID'lerinin sysfs'te olması | Tek başına hiçbir şey ifade etmiyor, driver bind'i ayrı |
| `CLV0001:00` ACPI cihazının enumerate olması | Aynı şekilde — enumerate ≠ bind |
| Doğrudan EC register yazımı | Mümkün ama bilerek reddedildi (bkz. §2) |

## 7. Arayüz katmanı (`gui/rgb-gui`)

```
rgb-gui  (GTK4 / libadwaita, Python)
   |  her eylemde bir süreç:  rgb <renk> | rgb brightness N | rgb load ...
   |  durum okuma:            rgb status --json
   v
bin/rgb   ← tüm kurallar burada
   v
sysfs
```

### Arayüz sysfs'e neden dokunmuyor

Alternatif, doğrulamayı ve kanal sırasını Python'da tekrar yazmaktı. Reddedildi:
`multi_index` sırası, `brightness=0` iken otomatik açma, profil adı doğrulaması,
"sysfs'e yazmadan önce her şeyi doğrula" kuralı — bunların hepsi `bin/rgb`'de ve
ikinci bir uygulama yazılsaydı zamanla ayrışırlardı. CLI'da düzeltilen bir hata
arayüzde yaşamaya devam ederdi. Süreç başlatma maliyeti ölçüldü: `rgb 255 0 0`
2.1 ms, `rgb status --json` 2.7 ms. Sürüklemedeki 66 ms'lik adım aralığının çok
altında, yani insan hızında görünmez.

### Durum okuma neden JSON

Arayüz `rgb status --json` kullanır. Türkçe `rgb status` çıktısını ayrıştırmak,
kullanıcıya giden metni farkında olmadan bir API'ye çevirirdi: bir kelimeyi
değiştirdiğin anda arayüz sessizce bozulurdu. JSON çıktısı profilleri de içerir,
böylece arayüz `/var/lib/rgb` içine hiç bakmaz.

Bozuk profiller listeden gizlenmez, `"rgb": null` ile bildirilir. Gizlemek,
kullanıcının profilin kendiliğinden kaybolduğunu sanmasına ve silip yeniden
oluşturamamasına yol açardı.

### Canlı önizleme ve `RGB_NO_SAVE`

Renk çarkı sürüklenirken saniyede ~15 komut çalışır (son değer kazanır, ara adımlar
atılır). Bu adımlar `RGB_NO_SAVE=1` ile çalışır ve `/var/lib/rgb/color`'a yazmaz.
İki sebep: her piksel hareketinde disk yazımı gereksiz, ve yarıda bırakılan bir
sürükleme boot'ta geri yüklenecek renk olmamalı. Fare bırakıldığında komut bir kez
daha, bu kez değişkensiz çalışır — kayıt orada olur.

### Ton çubuğu neden HSV "value" değil

İlk sürümde çarkın yanındaki çubuk saf HSV *value* idi: aşağı çekmek `multi_intensity`'yi
ölçekliyordu. Kullanıcı "bozuk, parlaklık gibi davranıyor" diye bildirdi ve haklıydı —
bu LED'de iki şey fiziksel olarak aynı sonucu veriyor:

```
51 0 0   @ brightness 255      ≈      255 0 0  @ brightness 51
```

Yani çubuk, lamba parlaklığı kaydırıcısının pahalı bir tekrarıydı. Ölçümle doğrulandı
ki çubuk `brightness`'a hiç dokunmuyordu; sorun kodda değil tasarımdaydı.

Şimdiki çubuk **ortalanmış bir açık/koyu rampası**:

| Konum | Ne yapar | HSV ekseni |
|---|---|---|
| orta | çarkın verdiği rengin kendisi | — |
| yukarı | beyaza doğru — aynı tonun daha soluğu | doygunluk ↓ |
| aşağı | siyaha doğru — aynı tonun daha koyusu | değer ↓ |

İki yön iki farklı eksene gidiyor, çünkü "daha açık" doygunluk düşürmek, "daha koyu"
değer düşürmek demek. Bu, parlaklığın yapamadığı şeyi yapıyor: parlaklık tüm rengi
ölçekler, doygunluk ise rengi beyaza yaklaştırır — `255 128 128` hiçbir parlaklık
ayarıyla `255 0 0`'dan elde edilemez.

`compose_tone` / `decompose_tone` çifti bunun ileri ve geri dönüşümü; gidiş-dönüş
76 368 renklik örneklemde sapmasız. Ters dönüşüm `v == 1` durumunda belirsiz
(doygunluğu hem çarkın yarıçapı hem çubuğun üst yarısı düşürebilir); orada çubuk
ortada varsayılıyor, böylece dışarıdan gelen renk çarkta doğru noktada görünüyor.

Geriye tek bir "ne kadar parlak" kontrolü kalıyor — "Lamba parlaklığı" — ve o
`brightness`'a, yani §4'teki tabloda GNOME + systemd-backlight'a ait olan değere yazıyor.

### Çark ve çubuk klavyeyle de kullanılır

`ColorWheel` ve `ValueBar` özel `Gtk.DrawingArea`'lar; GTK bunlara varsayılan olarak
odak vermiyor ve ekran okuyucuya "generic" görünüyorlar. İkisi de `focusable`,
`AccessibleRole.SLIDER` ve `EventControllerKey` ile donatıldı (ok tuşları adım,
Shift ile büyük adım). Aksi halde uygulamanın ana kontrolü fare olmadan hiç
erişilemez, tek klavye yolu hex kutusu olurdu — ve bu hiçbir yerde yazmıyordu.

Tuşla gelen değişiklik doğrudan kalıcı uygulanır, throttle'a girmez: sürüklemeden
farklı olarak tuşa basmak tek ve kesin bir eylemdir, "ara adım" diye bir şey yok.

### Dış değişiklikleri yakalama

Parlaklık GNOME kaydırıcısından veya Fn tuşlarından da değişir. Arayüz sysfs'i
yoklamaz; UPower'ın `BrightnessChanged` D-Bus sinyalini dinler. Sysfs dosyaları
inotify ile güvenilir şekilde izlenemediği için yoklama tek alternatifti.
