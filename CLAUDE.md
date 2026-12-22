# CLAUDE.md

Guidance for Claude Code (claude.ai/code) when working in this repository.

## Mimari: `docs/ARCHITECTURE.md`

Kendiliğinden yüklenmez. Davranış değiştirmeden ya da bir şeyi "sadeleştirmeden" önce ilgili
bölümü oku: donanım/sysfs §1-3, parlaklık ve renk sahipliği §4, izin/udev/systemd/uyku §5,
elenmiş yollar §6, arayüz §7, dil ve tema §8. Yazım düzeltmesi gibi küçük işlerde gerekmez.

That file is the single source of truth for how the hardware chain works, which layer
owns what, and which design decisions must not be "simplified" away. It is written for
any developer, not only for an assistant — keep it that way, and put new architectural
reasoning there rather than here.

## Conventions specific to working in this repo

- **Geliştirme dili Türkçe, ürün dili iki dilli.** Sınır net:
  - **Türkçe kalır:** script yorumları, `README.md`, `docs/`, test adları, commit
    mesajları. Buradaki gerekçe metinleri projenin hafızası ve tek okuru Türkçe.
  - **İngilizce:** kod tanımlayıcıları (fonksiyon/değişken/mesaj anahtarı adları).
  - **İki dilli:** kullanıcıya giden her metin. Taban İngilizce, üstüne Türkçe
    biniyor — `bin/rgb` içinde `msg_init`, `gui/rgb-gui` içinde `TEXTS`.
- **Kullanıcıya giden yeni bir metni asla doğrudan yazma**, kataloga anahtar ekle:
  `die/warn/say <anahtar> <arg...>` (bash), `_( "anahtar", arg... )` (Python).
  İki katalog da güncellenir; `tests/run.sh` anahtar kümelerini karşılaştırıyor ve
  eksik olanı yakalıyor. Sıralaması dile göre değişen argümanlarda `%1$s` kullan.
- **`README.md`'nin baştaki uyumluluk bölümü İngilizce.** Depo GitHub'da ve o
  bölümün tek okuru, laptop modelini İngilizce arayıp buraya düşen yabancı.
  "Bu araç benim makinemde işe yarar mı" sorusunun cevabı Türkçe olsaydı hiç
  okunmazdı. Bölümün altındaki `---` çizgisinden sonrası yine Türkçe — çeviri
  yapma, bölümü Türkçeleştirme.
- **Dil ve tema tercihi `~/.config/rgb/config`'de ve iki taraf da aynı dosyayı
  okuyor.** Yolu bir tarafta değiştirirsen diğerini de değiştir; `tests/run.sh`
  yolun ve dil kararının eşleştiğini kontrol ediyor.
- Comments here carry *rationale*, not restatement. When a fix prevents a real failure,
  record the failure — that is the house style and it is load-bearing. Örnek:
  `brightness=0` iken renk yazmanın sessizce hiçbir şey yapmaması, `apply_color`
  içindeki otomatik açma davranışının varlık sebebidir ve yorumda böyle yazar.

## Load-bearing rules

- **Asla EC register'larına doğrudan yazma.** DSDT'de yolları biliniyor (`ARCHITECTURE.md`
  §2) ama araç yalnızca `/sys/class/leds/rgb:kbd_backlight` üzerinden çalışır. Kernel
  sürücüsü WMI/ACPI/EC sırasını zaten doğru yapıyor; userspace'ten girmek firmware
  uyumsuzluğu riski.
- **Parlaklığı sysfs'e doğrudan yazma; UPower D-Bus'ı tercih et.** GNOME'un kaydırıcısı
  UPower'ı dinliyor. Sysfs'e yazmak kaydırıcıyı gerçeklikten kopartır. Sysfs yazımı
  yalnızca fallback.
- **`multi_index` sırasını varsayma, oku.** Bu donanımda `red green blue`, ama
  `order_channels` / `read_color` sırayı dosyadan alır.
- **`rgb restore` parlaklığa dokunmaz.** Parlaklık `systemd-backlight`'ın alanı; iki
  taraf aynı değeri yazarsa boot'ta yanıp sönme olur.
- **Değer üreten fonksiyonlar sonucu stdout'a değil global'e yazar**
  (`PARSED`, `ORDERED`, `CUR_RGB`). `"$(fonksiyon)"` alt kabuk açar ve içindeki `die`
  yalnızca alt kabuğu öldürür — script doğrulama hatasından sonra bozuk veriyle devam
  eder. Bu gerçekten yaşandı: `rgb 300 0 0` hata basıp yine de sysfs'e yazıyordu.
  Yeni bir yardımcı fonksiyon eklerken bu kurala uy.
- **Baştaki sıfırları huniye girişte normalize et, çıkışta değil.** `10#`
  normalizasyonu bir ara adıma (`order_channels`) konulduğunda yalnızca sysfs'e
  giden değer düzeldi; `to_hex` ve `save_state` ham dizeyi almaya devam etti ve
  `08 09 10` profili kullanıcıya ham `printf: 08: invalid octal number` + yanlış
  hex + durum dosyasına `08 09 10` demekti. Renk yolunda huni `apply_color`,
  parlaklıkta `set_brightness_raw`.
- **Sysfs'e yazmadan ÖNCE her şeyi doğrula.** Yarım uygulanmış durum bırakma: bozuk bir
  profilde renk yazılıp parlaklıkta ölmek klavyeyi tutarsız bırakıyordu.
- **Profil adları üç komutta da aynı doğrulamadan geçer** (`require_profile_name`).
  Yalnızca `save` doğruladığında `rgb delete ../../dosya` gerçekten siliyordu.
- **Dil `export LC_ALL=C`'den ÖNCE saptanır.** O satır ayrıştırma doğruluğu için
  locale'i sabitliyor; sonrasında `LANG`'a bakan her kod `C` görür ve sistem dili
  Türkçe olan makinede arayüz İngilizce açılırdı. `LOCALE_HINT` bu yüzden dosyanın
  en başında, o satırın üstünde duruyor.
- **`tests/run.sh` de `LC_ALL=C` ile çalışır.** Aynı tuzağın ikinci hâli: tr_TR
  collation'da `i` harfi `[a-z]` aralığından düşüyor ve testin kendi `grep`'i
  `black_warning`'i `black_warn` diye kesiyordu — paket geliştiricinin `LANG`'ına
  göre yeşil/kırmızı oluyordu.
- **`led_init` sysfs'ten okunan sabitleri bir kez alır** (`LED_MAX`, `LED_IDX`) ve
  geçerliliklerini orada doğrular. Alt komutlarda tekrar `cat` etme.
- Yeni bir alt komut eklerken hem `usage()` hem `README.md` güncellenir.

## Doğrulama

Değişiklikten sonra "oldu" demeden önce:

```bash
bash -n bin/rgb install.sh uninstall.sh tests/run.sh   # sözdizimi
shellcheck bin/rgb install.sh uninstall.sh             # varsa
./tests/run.sh                  # regresyon paketi — gerçek donanıma dokunmaz
python3 -m py_compile gui/rgb-gui && rm -rf gui/__pycache__
desktop-file-validate gui/dev.salih.RgbKbd.desktop
systemd-analyze verify systemd/*.service

sudo ./install.sh               # kurulum idempotent olmalı, tekrar tekrar çalışabilir
rgb status && rgb red && rgb brightness 50 && rgb save t && rgb load t && rgb delete t
RGB_LANG=en rgb status && RGB_LANG=tr rgb status   # iki dil de basıyor mu
sudo systemctl start rgb-restore.service && systemctl status rgb-restore.service
```

**`tests/run.sh` her düzeltmede büyür.** Yeni bir hata bulunduğunda önce oraya bir
vaka eklenir, sonra düzeltilir; yoksa aynı hata geri geliyor.

`bin/rgb` veya `gui/rgb-gui` değiştiyse **kurulumu tazelemeden** elle deneme yapma:
`/usr/local/bin/rgb` eski kalırsa arayüz "JSON döndürmedi" hata sayfası gösterir ve
sebebi kodda aranır.

Sysfs'e gerçekten yazıldığını gözle doğrula — dosyaya yazmanın başarılı dönmesi ışığın
değiştiği anlamına gelmez. Renk değişimini kullanıcıya sor.
