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

### Uyku sonrası: `After=suspend.target` neden "uyandıktan sonra" demek

`rgb-resume.service` hem `After=` hem `WantedBy=` ile `suspend.target`'a bağlı ve bu,
"o zaman ünite uykuya DALARKEN çalışıyor" diye iki ayrı incelemede rapor edildi.
Yanlış — ama sezgiye aykırı olduğu için burada duruyor, yoksa üçüncü kez rapor edilir.

Zincir şöyle (`systemctl show suspend.target -p After -p Requires` ve
`systemctl cat systemd-suspend.service` ile doğrulanır):

```
sleep.target
   ↓ After
systemd-suspend.service      Type=oneshot, ExecStart=systemd-sleep suspend
   ↓ After                   ^ bu süreç uykuyu KAPSAR: makine burada donar,
suspend.target                 uyanınca aynı süreç geri döner ve biter
   ↓ After
rgb-resume.service
```

Kritik ayrıntı `systemd-suspend.service`'in oneshot olması. Uykuya dalma ve uyanma
tek bir sürecin içinde: `ExecStart` uykudan önce başlıyor, uyandıktan sonra bitiyor.
`suspend.target` ondan **sonra** sıralandığı için, hedefe `After=` ile bağlanan her
şey uyanma tarafında koşar. `WantedBy=` de bizi aynı işleme (transaction) sokar,
sıralamayı `After=` söyler — ikisi farklı şeyler ve burada ikisi de gerekli.

Bu makinenin kendi günlüğü:

```
19:32:57.157  Reached target Sleep.
19:52:51.176  systemd-sleep[49834]: System returned from sleep operation 'suspend'.
19:52:51.184  Starting Uyku sonrası klavye RGB rengini geri yükle...
```

Yirmi dakika uyku, ünite uyanmadan **7,7 ms sonra** başlıyor.

İncelemede önerilen alternatif — `Before=sleep.target` + `RemainAfterExit=yes` +
`ExecStop=` — systemd'nin *uyku öncesi/sonrası çift kancası* için tarif ettiği
kalıp: uykuya dalmadan önce bir şey yapıp uyanınca geri almak. Bizim işimiz tek
taraflı, "uyandıktan sonra rengi yaz". Onu bu kalıba sokmak `ExecStart=/bin/true`
gibi boş bir adım eklemek ve asıl işi `ExecStop`'a saklamak demek — aynı sonucu
daha dolambaçlı anlatan bir ünite.

`hibernate` tarafı **bu makinede denenemiyor**, ve sebebi kodda değil kurulumda:

```
$ swapon --show
NAME       TYPE       SIZE USED PRIO
/dev/zram0 partition 15,4G 1,6M  100

$ systemctl hibernate
Call to Hibernate failed: Not enough suitable swap space for hibernation
available on compatible block devices and file systems
```

Tek takas alanı zram, yani RAM'in kendisi — makine kapanınca uçuyor, dolayısıyla
hibernate imajını tutamaz. `/sys/power/resume` `0:0` ve çekirdek komut satırında
`resume=` yok; `logind`'in `CanHibernate` çağrısı da `"na"` diyor.

Yani ünitedeki `hibernate.target` satırları bu makinede hiç tetiklenmiyor. Gerçek
bir takas bölümü (RAM kadar) ve `resume=` parametresi olan bir kurulumda
mekanizma suspend ile aynı — `systemd-hibernate.service` de oneshot ve
`hibernate.target` ondan sonra sıralı — ama bu bir çıkarım, ölçüm değil.
Denemek isteyen `journalctl -u rgb-resume.service -b` çıktısında "Starting..."
satırının `System returned from sleep operation 'hibernate'` satırından **sonra**
geldiğini görmeli.

### `/var/lib/rgb` tehdit modeli

Dizin `video` grubuna yazılabilir (§5), yani "grup üyesi bir başkası" bir saldırgan
adayı. Somut endişe şu: `>` sembolik linki **takip eder** ve sarkan linkte hedefi
oluşturur, dolayısıyla oraya link koyan biri `sudo rgb ...` çağrısına root olarak
keyfi bir dosyayı yazdırabilirdi.

Dört ayrı savunma var ve dördü de `tests/run.sh`'ta:

1. **Yazma yolları link kontrol eder** — `save_state` ve `cmd_save`. Önceden
   yerleştirilmiş link (asıl ulaşılabilir saldırı) yakalanır, hedefe dokunulmaz.
2. **Okuma yolları da eder** — `cmd_load`, `cmd_list`, `status --json` ve root
   olarak koşan `restore`, `[[ -f $f && ! -L $f ]]` istiyor. Sonuncusu ayrıca
   FIFO'da asılmamak için: bir boru dosyası root servisini boot'ta bekletirdi.
3. **Sticky bit** — dizin `drwxrwsr-t`. Yazılabilir olsa da `unlink`/`rename`
   yalnızca dosyanın sahibine, dizinin sahibine ve root'a açık. Yani var olan bir
   `color` dosyası, sahibi olmayan bir grup üyesi tarafından linkle
   **değiştirilemez**.
4. **Hiçbir hata mesajı dosya içeriği taşımaz** — yalnızca yolu. `restore_corrupt`
   bunu baştan yapıyordu, `profile_corrupt` ve `profile_bri_invalid` yapmıyordu:
   ikisi de okudukları satırı mesaja gömüyordu. Kural şu — 2. maddedeki kontrol
   ile okuma iki ayrı adım olduğu sürece, o kontrolü kazanan biri root'un
   okuyabildiği bir dosyanın satırını `sudo rgb load` çıktısına (ya da journal'a)
   düşürebilir. İçeriği hiç basmamak bu kanalı savunmadan bağımsız kapatıyor ve
   teşhisten bir şey götürmüyor: yol mesajda, bakmak isteyen dosyaya bakar.

Geriye kalan artık risk dürüstçe şu: kontrol ile yazma iki ayrı adım (TOCTOU) ve
aradaki mikrosaniyelik pencerede dosya değiştirilebilir. Sömürmek için saldırganın
aynı anda (a) `video` grubunda olması, (b) hedef dosyanın sahibi olması — yoksa
sticky bit `unlink`'i reddeder — ve (c) yarışı kazanması gerekir. (b) sağlanıyorsa
saldırgan dosyayı zaten doğrudan yazabiliyor, yani pencere yeni bir yetki vermiyor.

Bash'te bunu tam kapatmanın yolu `O_NOFOLLOW` ile atomik açmak, ki bash'te yok.
İki alternatif de bilerek reddedildi:

| Alternatif | Neden hayır |
|---|---|
| Geçici dosyaya yazıp `mv` ile üzerine al | `rename` linki takip etmediği için TOCTOU'yu kapatır, **ama** sticky dizinde başkasının dosyasının üzerine `rename` yapılamaz. Bugün grup yazma hakkıyla renk kaydedebilen ikinci bir `video` üyesi bunu yapamaz olurdu — gerçek bir gerileme, teorik bir kazanç için |
| `python3` ile `os.open(..., O_NOFOLLOW)` | CLI bilerek saf bash: `rgb-restore` boot'ta sertleştirilmiş bir ünitede koşuyor ve oraya bir Python bağımlılığı sokmak, kapattığından fazlasını açar |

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
~2.7 ms, `rgb status --json` ~2.7 ms (200 çağrılık ortalama, 12 Ağustos 2026,
bu makinede — birkaç onluk ms'lik sapma sistem yüküne göre normal, sayı ölçek
göstermek için, kesin değer için değil). Sürüklemedeki 66 ms'lik adım aralığının
çok altında, yani insan hızında görünmez.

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

`RGB_NO_SAVE` bir iç protokol değil: `rgb --help` içinde iki dilde belgeli, kamuya
açık bir değişken. Yalnızca `1` değeri açık sayılır; başka her değer kapalıdır.
Arayüz tarafındaki sözleşme üç durumlu ve her ikisi de bilerek yazıldı:

| Yol | Ne yapıyor | Neden |
|---|---|---|
| eşzamanlı çağrı (`Cli._env`) | miras alınan `RGB_NO_SAVE`'i **düşürür** | `RGB_NO_SAVE=1 rgb-gui` ile hata ayıklayan biri, farkında olmadan hiçbir rengin kaydedilmediği bir arayüz çalıştırıyordu |
| eşzamansız çağrı (`Cli.spawn`) | değeri **her iki dalda da** açıkça kurar (`"1"`/`"0"`) | tek yanlı `if no_save:` yazıldığında, arayüzün kendisi `RGB_NO_SAVE=1` ile başlatılmışsa kalıcı kayıt yolu da sessizce önizlemeye dönüşüyordu |

Yani kural şu: **arayüz hiçbir zaman miras alınan değere güvenmez, her çağrıda
kendi kararını yazar.** Dil geçirmedeki gerekçenin (§8) aynısı — ayrışabilecek
iki kaynak varsa, arayüz olanı kazandırır.

### "Son değer kazanır" iki seviyede ayrı ayrı gerekiyor

`Throttle` son değeri **kuyruk** seviyesinde seçiyor: ara adımlar hiç doğmuyor.
Bu yetmiyordu, çünkü doğan süreçlerin **iniş sırası** garanti değildi. `spawn`
fire-and-forget'ti; arka arkaya doğurulan iki `rgb`'den hangisinin önce
`multi_intensity`'ye yazacağı çekirdeğin zamanlayıcısına kalıyordu:

```
t=132  spawn(v2)  önizleme
t=140  bırakma -> senkron rgb v3  (kalıcı kayıt burada)
t=143  v2 nihayet sysfs'e yazıyor
```

Sonuç: LED `v2`'de, `/var/lib/rgb/color` `v3`'te. Kullanıcının gördüğü "bıraktığım
renk tutmadı", bir sonraki boot'ta da `rgb restore` `v3`'ü yazdığı için renk
kendiliğinden değişmiş gibi görünüyor. Parlaklık tarafı daha kötü: orada arkadan
gelen bir kalıcı çağrı yok, ters dönen sıra yanlış değeri **kalıcı** bırakıyor.

İki seviyeli sözleşme:

| Seviye | Mekanizma | Garanti |
|---|---|---|
| kuyruk | `Throttle` | saniyede en fazla 15 çağrı, aradakiler atılır |
| süreç | `Cli.spawn(..., key=)` | anahtar başına **tek uçan süreç**; uçarken gelen değer bekler, bekleyenin üzerine yazılır |
| bırakma | `Cli.settle(key)` | kalıcı yazımdan önce uçanı bekler, bekleyeni kuyruktan alıp döndürür |
| yeni eylem | `Window._flush_pending()` | profil/hazır renk komutundan **önce** bekleyen klavye rengini ve parlaklığı uygular |

`key` aynı sysfs değerini yazanları grupluyor (`"color"` / `"brightness"`).
Hepsini tek kuyruğa koymak renk önizlemesinin parlaklığı bekletmesi demekti —
farklı dosyalar, aralarında sıralanacak bir şey yok.

`settle`'ın bedeli bırakma anında bir `rgb` çalışması kadar bloklama (ölçülen
~2,7 ms — yukarıdaki §7 girişindeki ölçümle aynı kaynak), yani insan hızında
görünmez. Beklememenin bedeli yukarıdaki `t=143`.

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

`ColorWheel` ve `ToneBar` özel `Gtk.DrawingArea`'lar; GTK bunlara varsayılan olarak
odak vermiyor ve ekran okuyucuya "generic" görünüyorlar. İkisi de `focusable`,
`AccessibleRole.SLIDER` ve `EventControllerKey` ile donatıldı (ok tuşları adım,
Shift ile büyük adım). Aksi halde uygulamanın ana kontrolü fare olmadan hiç
erişilemez, tek klavye yolu hex kutusu olurdu — ve bu hiçbir yerde yazmıyordu.

Çarkın AT-SPI'daki sayısal değeri (`VALUE_NOW`) yalnızca **tonu** izler, çünkü
AT-SPI'da iki eksenli bir değer rolü yok. Doygunluk `VALUE_TEXT` ile bildiriliyor
("ton 210 derece, doygunluk %80") ve sözleşme gereği `VALUE_TEXT` varsa sayısal
değerin önüne geçiyor — ekran okuyucunun okuduğu şey o. Doygunluğu ayrı bir
kaydırıcıya bölmek "tek bir iki eksenli yüzey" olmanın kendisini bozardı, o yüzden
bilerek bölünmedi. Ödün şu: `VALUE_TEXT`'i yok sayan bir istemci doygunluğu göremez.

Tuşla gelen değişiklik de sürükleme gibi throttle'dan geçer — ilk tasarımda
geçmiyordu ve burada "tuşa basmak tek ve kesin bir eylemdir" diye yazıyordu. Yanlış
çıktı: ok tuşunun otomatik tekrarı basılı tutulduğunda saniyede ~30 adım üretiyor,
yani sürüklemeden daha hızlı. Her adım `/var/lib/rgb/color`'a yazınca disk trafiği
sürüklemedekinin iki katına çıkıyordu.

Şimdi önizleme anında, kalıcı kayıt seri bittikten `KEY_COMMIT_MS` (300 ms) sonra
oluyor. Bunun bir bedeli var ve ödeniyor: 300 ms dolmadan pencere kapanırsa bekleyen
kayıt düşerdi — LED'de yeni renk, durum dosyasında eski renk, bir sonraki boot'ta
`rgb restore` eskisini geri getiriyor ve renk kendiliğinden değişmiş görünüyordu.
`_on_close` bu yüzden bekleyen kaydı atmadan önce **bir kez çalıştırır**. Aynı yol
dil değişiminde de geçiliyor, çünkü `_rebuild()` pencereyi `close()` ile yıkıyor.

### Dış değişiklikleri yakalama

Parlaklık GNOME kaydırıcısından veya Fn tuşlarından da değişir. Arayüz sysfs'i
yoklamaz; UPower'ın `BrightnessChanged` D-Bus sinyalini dinler. Sysfs dosyaları
inotify ile güvenilir şekilde izlenemediği için yoklama tek alternatifti.

## 8. Dil ve tema

Araç iki dilli: taban İngilizce, üstüne Türkçe biniyor. Depo GitHub'da ve "bu araç
benim makinemde çalışır mı" diye gelen okur Türkçe bir arayüzden hiçbir şey
anlamazdı; öte yandan aracın tek gerçek kullanıcısı Türkçe konuşuyor. İkisini de
karşılamanın yolu seçilebilir dil.

**Yorumlar, `docs/` ve `README.md` Türkçe kalır.** Çevrilen yalnızca kullanıcıya
giden metin. Yorumlardaki gerekçeler projenin hafızası ve onları çevirmek hiçbir
okura hizmet etmezdi.

### Kim neyi çeviriyor

| Katman | Mekanizma | Yer |
|---|---|---|
| `bin/rgb` | `MSG` ilişkisel dizisi, `die`/`warn`/`say <anahtar>` | `msg_init` |
| `gui/rgb-gui` | `TEXTS` sözlüğü, `_("anahtar", arg...)` | modül başı |
| Yardım metni | iki ayrı heredoc | `usage_en` / `usage_tr` |
| Menü girdisi | `.desktop` `Name[tr]=` | masaüstü çiziyor, uygulama değil |

Yardım metni bilerek katalogda değil: 40 satırlık hizalı bir bloğu anahtar anahtar
bölmek onu okunmaz yapardı ve hizası ilk düzenlemede bozulurdu.

### gettext neden yok

`.po`/`.mo` derleme adımı gerektiriyor ve `install.sh`'a `msgfmt` bağımlılığı +
katalog kurulumu eklerdi. Toplam ~100 metin için bu, kazandırdığından fazlasını
götürüyor. Kataloglar script içinde literal olduğu için `LC_ALL=C` (bkz. §aşağı)
çıktı dilini etkilemiyor.

### LC_ALL=C tuzağı — iki kez

`bin/rgb` ayrıştırma doğruluğu için `export LC_ALL=C` yapıyor (tr_TR collation'da
`[A-Za-z0-9]` aralığından `i`/`I` düşüyor). Bunun dil seçimiyle kesişmesi iki ayrı
hataya yol açacaktı:

1. **Betikte:** `LC_ALL=C`'den sonra `LANG`'a bakmak her zaman `C` der, yani sistem
   dili Türkçe olan makinede arayüz İngilizce açılırdı. `LOCALE_HINT` bu yüzden o
   satırın **üstünde**, ham değeri saklıyor.
2. **Testte:** `tests/run.sh` kendi `grep`'lerini yapıyor ve C locale'inde değildi.
   Katalog taramasındaki `[a-z_]+` anahtarları ilk `i` harfinden kesiyordu
   (`black_warning` → `black_warn`), yani test geliştiricinin `LANG`'ına göre
   yeşil ya da kırmızı oluyordu. Paket artık kendisi de `LC_ALL=C` ile koşuyor.

### Dilin kaynağı: tek dosya, iki okuyucu

```
~/.config/rgb/config        lang=en|tr|auto     theme=system|light|dark
   |                                |
   |  (okur)                        |  (yalnızca arayüz okur)
   v                                v
bin/rgb  <--- RGB_LANG ezer --- gui/rgb-gui
```

Öncelik iki tarafta da aynı: `RGB_LANG` > yapılandırma > sistem locale > `en`.

Yolun kendisi de sabit değil, iki tarafta da aynı sırayla çözülüyor:
`RGB_CONFIG_DIR` > `XDG_CONFIG_HOME/rgb` > `~/.config/rgb`. Yukarıdaki şema
yaygın hâli gösteriyor; `XDG_CONFIG_HOME`'u kaydırmış bir kullanıcıda dosya
başka yerdedir ve iki taraf yine aynı yere bakar. `RGB_CONFIG_DIR` bir test
kancası — `RGB_LED` ve `RGB_STATE_DIR` gibi, `tests/run.sh` sahte ağacı bununla
kuruyor ve bu yüzden kullanıcıya giden yardım metninde belgelenmiyor.

### Üçüncü bir okuyucu var: root servisleri

`rgb-restore` ve `rgb-resume` `ProtectHome=yes` ile koşuyor, yani yukarıdaki
dosyaya **hiç erişemiyorlar**. Buradan "journal mesajları hep İngilizce" sonucu
çıkarılmıştı ve bir süre `bin/rgb`'de yorum olarak yazılı durdu. Yanlıştı: zincir
dört adımlı ve dosya düştüğünde bir sonraki adım devrede kalıyor —

```
RGB_LANG  >  yapılandırma  >  sistem locale  >  en
             ^ ProtectHome    ^ systemd bunu /etc/locale.conf'tan
               burayı keser     sistem servislerine geçiriyor
```

`LANG=tr_TR.UTF-8` olan bir makinede boot günlüğü Türkçe basıyor. Doğru ifade
şu: **root servisleri kullanıcı tercihini görmez, sistem dilini görür.** Karar
yine de bilinçli — dil bir kullanıcı tercihi ve `ProtectHome`'u bir çeviri için
gevşetmeye değmez.

Aynı ortamın ikinci sonucu: `HOME` systemd altında tanımsız olabiliyor. Yol
çözümündeki `${HOME:-}` bu yüzden var; kalkarsa `set -u` betiği tam da boot'ta
öldürür ve kullanıcının göreceği tek şey klavyenin beyaz açılması olur, sebebi
yalnızca journal'da kalır. `tests/run.sh` `HOME` tanımsızken hem komutun
yaşadığını hem de dilin sistem locale'ini izlediğini sınıyor.

Ayarın `/var/lib/rgb` altında **olmamasının** sebebi: orası makine durumu ve root'a
ait, bu ise kullanıcı tercihi. Aynı ayrım kaldırmada da geçerli:
`uninstall.sh --purge` `/var/lib/rgb`'yi siler, yapılandırmaya dokunmaz. GSettings daha "GNOME'ca" olurdu ama şema derleyip
kurmak `install.sh`'a bir adım daha ekler ve bash tarafı her çalıştırmada bir
`gsettings` forku yapardı (2 ms'lik bir komutta kayda değer). Düz metin ikisinin de
ucuza okuyabildiği tek biçim — ve kullanıcı dosyayı elle de düzenleyebiliyor.

Arayüz her `rgb` çağrısına `RGB_LANG`'ı **açıkça** geçiriyor. CLI dili kendi de
çözebilir, ama arayüzdeki seçim henüz diske yazılmamışken ikisi ayrışabilirdi:
Türkçe pencerede İngilizce bir hata toast'ı. `tests/run.sh` dokuz farklı
(ortam, dosya, locale) bileşiminde iki tarafın aynı dile vardığını doğruluyor —
ayrışmanın sessizce olabileceği tek yer burası.

`status --json` dilden bağımsız, ama artık bir `lang` alanı taşıyor. Arayüz onu
kullanmıyor; ayrışma olduğunda hangi tarafın kaydığını görebilmek için orada.

### Dil değişince pencere yeniden kuruluyor

`_rebuild()` pencereyi yıkıp yenisini kuruyor. Alternatif, çevrilebilir her
widget'ın referansını tutup bir `retranslate()` yazmaktı: kırk kadar widget, ve
yeni bir etiket eklerken listeye eklemeyi unutmak yarı çevrilmiş bir pencere
bırakırdı — hiçbir test de yakalamazdı. Yeniden kurmak durumu da tazeliyor; renk
ve profiller zaten `refresh()` ile CLI'dan geliyor, pencerede saklanan bir şey yok.

Yeni pencere eskisi kapanmadan **önce** kuruluyor: son pencere yok edilince
GApplication çıkmaya hazırlanıyor, sıra tersine dönerse uygulama kendini kapatır.

### Tema

`Adw.StyleManager` ile `DEFAULT` / `FORCE_LIGHT` / `FORCE_DARK`. `FORCE_*` yalnızca
bu uygulamayı etkiliyor; sistem genelinde bir şey değiştirmiyoruz. Tema `do_activate`
içinde uygulanıyor — `Adw.StyleManager` ancak libadwaita başlatıldıktan sonra
anlamlı ve bunu `Adw.Application`'ın startup'ı yapıyor.

Değer her `do_activate`'te **dosyadan yeniden okunuyor** (`current_theme`), bir kez
yakalanıp saklanmıyor. İlk sürüm başlangıç değerini `Application.theme`'e alıyordu
ve `FLAGS_NONE` altında `activate` çalışan örneğe iletildiği için — uygulama
açıkken menüden tekrar tıklamak yeter — oturum içinde Koyu'ya alınan tema, dosyada
`theme=dark` yazmasına rağmen eskisine geri dönüyordu.

Dilden farklı olarak tema değişimi pencereyi yeniden kurmuyor: libadwaita renk
şemasını canlı uyguluyor.

### Yüzde işaretinin yeri de çeviridir

`%70` (Türkçe) ve `70%` (İngilizce). Bu dört yerde `"%%%d" % pct` diye sabitlenmişti
ve kataloğa taşınan onca metnin arasında gözden kaçtı: İngilizce pencere `%70`
gösterirken CLI aynı anda `70%` basıyordu. Artık `pct` anahtarından geliyor.
Genel ders: çeviri taraması "harf içeren string" diye yapılırsa biçim dizeleri
elekten geçer — `tests/run.sh` bu yüzden koda karşı ayrıca `%%%d ... %` deseni
arıyor.
