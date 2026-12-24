#!/usr/bin/env bash
#
# rgb regresyon testleri:  ./tests/run.sh
#
# Gerçek donanıma DOKUNMAZ. RGB_LED ve RGB_STATE_DIR sahte bir dizine yönlendirilir —
# bin/rgb bu iki değişkeni tam da bunun için okuyor.
#
# Buradaki her vaka gerçekten yaşanmış bir hatadır. Yeni bir hata bulunduğunda önce
# buraya bir satır eklenir, sonra düzeltilir; yoksa aynı hata geri geliyor.

set -uo pipefail

# Paketin KENDİ metin işlemesi de C locale'inde olmalı — bin/rgb'deki sebebin
# aynısı, bir kez de burada yaşandı: tr_TR collation'da 'i' harfi [a-z] aralığından
# düşüyor ve katalog taramasındaki 'grep -oE "[a-z_]+"' anahtarları ilk 'i'den
# kesiyordu ('black_warning' -> 'black_warn'). Test yeşil/kırmızı olması gerekenden
# bağımsız olarak geliştiricinin LANG'ına göre değişiyordu. 'sort'/'comm' de aynı
# sebeple burada sabitleniyor.
#
# Locale'e bakan vakalar (tr_TR bölümü, Dil bölümü) bunu kendi çağrılarında eziyor.
export LC_ALL=C

# Atama ile readonly ayrı — install.sh'daki aynı sebep. Burada set -e de yok,
# o yüzden hata elle yakalanıyor: SRC boş kalsaydı paket $SRC/bin/rgb'yi
# /bin/rgb diye arayıp "dosya yok" değil, sessizce yanlış şeyi test ederdi.
SRC=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd) \
	|| { echo "Kaynak dizin çözülemedi" >&2; exit 1; }
readonly SRC
readonly RGB="$SRC/bin/rgb"
TMP=$(mktemp -d) || { echo "mktemp başarısız" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

export RGB_LED="$TMP/led" RGB_STATE_DIR="$TMP/state"
# Çıktı dilini sabitle. İki sebep, ikisi de gerçek: (1) metne bakan testler
# geliştiricinin LANG'ına göre bir geçip bir kalırdı, (2) RGB_CONFIG_DIR olmadan
# testler kullanıcının gerçek ~/.config/rgb/config dosyasını okuyordu — yani
# makinede 'lang=tr' yazan biri için paket kırmızıya dönüyordu. Dile bağlı
# vakalar bu ikisini kendi içinde geçici olarak ezer.
export RGB_LANG=en RGB_CONFIG_DIR="$TMP/config"
# UPower yolunu kapat: sahte LED'de zaten devreye girmiyor ama testler gerçek
# D-Bus'a bağlı olmasın.
# gdbus'u gerçekten devre dışı bırak. Eskiden $TMP/bin hiç oluşturulmuyordu, yani
# bu satır etkisizdi: testler yalnızca set_brightness_raw'daki "LED gerçek mi"
# kontrolü sayesinde D-Bus'a gitmiyordu — yani yanlış sebeple güvendeydi.
mkdir -p "$TMP/bin"
printf '#!/bin/sh\nexit 1\n' >"$TMP/bin/gdbus"
chmod 0755 "$TMP/bin/gdbus"
export PATH="$TMP/bin:$PATH"

PASS=0 FAIL=0

# Testler arasında donanımı sıfırla. Her test bilinen bir durumdan başlamalı.
# İkisi ayrı: save/load zinciri LED'i sıfırlamak isterken kaydedilen profili
# korumak zorunda, yoksa test kendi kurduğu şeyi siliyor.
reset_led_only() {
	rm -rf "$TMP/led"
	mkdir -p "$TMP/led"
	printf '255\n' >"$TMP/led/max_brightness"
	printf '%s\n' "${1:-128}" >"$TMP/led/brightness"
	printf 'red green blue\n' >"$TMP/led/multi_index"
	printf '10 20 30\n' >"$TMP/led/multi_intensity"
}
reset_state() { rm -rf "$TMP/state"; mkdir -p "$TMP/state/profiles"; }
reset_led() { reset_state; reset_led_only "${1:-128}"; }

ok()   { PASS=$(( PASS + 1 )); printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad()  { FAIL=$(( FAIL + 1 )); printf '  \033[31m✗\033[0m %s\n' "$1"; printf '      %s\n' "${2-}"; }

# check <ad> <beklenen> <gerçek>
check() {
	if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1" "beklenen: [$2]  gerçek: [$3]"; fi
}

# check_rc <ad> <beklenen-rc> <komut...>
check_rc() {
	local name=$1 want=$2; shift 2
	"$@" >/dev/null 2>&1
	local got=$?
	if (( got == want )); then ok "$name"; else bad "$name" "beklenen rc=$want, gerçek rc=$got"; fi
}

section() { printf '\n\033[1m%s\033[0m\n' "$1"; }

# Komutu çalıştır ve sysfs'ten geri oku. Dönüş kodunun 0 olması yazıldığı anlamına
# gelmiyor — gerçekten dosyaya bakıyoruz.
cat_after_run() { "$RGB" "$@" >/dev/null 2>&1; tr -d '\n' <"$TMP/led/multi_intensity"; }

# --- renk ayrıştırma ---------------------------------------------------------

section "Renk ayrıştırma"
reset_led; check "adlandırılmış renk"  "255 0 0"     "$(cat_after_run red)"
reset_led; check "6 haneli hex"        "255 123 30"  "$(cat_after_run ff7b1e)"
reset_led; check "# ile hex"           "255 123 30"  "$(cat_after_run '#ff7b1e')"
reset_led; check "kısa hex"            "255 119 0"   "$(cat_after_run '#f70')"
reset_led; check "üç sayı"             "1 2 3"       "$(cat_after_run 1 2 3)"
reset_led; check "baştaki sıfır (08)"  "8 8 8"       "$(cat_after_run 08 08 08)"

# 'abc', 'dad', 'fed' geçerli hex olduğu için renk adı yazım hatalarını yutuyordu.
reset_led; check_rc "çıplak 3 hane reddedilir" 1 "$RGB" abc
# '@' ve '*' ilişkisel dizide özel indeks; ${COLORS[@]} tüm değerleri döndürüyordu.
reset_led; check_rc "'@' reddedilir" 1 "$RGB" @
reset_led; check_rc "'*' reddedilir" 1 "$RGB" '*'
# int64 taşması: "999...9" aritmetikte negatife dönüp "<= 255" testini geçiyordu.
reset_led; check_rc "20 haneli sayı reddedilir" 1 "$RGB" 99999999999999999999 0 0
reset_led; check_rc "256 reddedilir" 1 "$RGB" 256 0 0
reset_led; check_rc "eksik argüman reddedilir" 1 "$RGB" 255 0

# Doğrulama hatası sysfs'e HİÇ yazmamalı — yarım uygulanmış durum bırakmıyoruz.
reset_led
"$RGB" 300 0 0 >/dev/null 2>&1
check "geçersiz renk sysfs'e yazmaz" "10 20 30" "$(tr -d '\n' <"$TMP/led/multi_intensity")"

# --- locale ------------------------------------------------------------------

section "Locale (tr_TR)"
# LC_COLLATE=C yetmiyordu: LC_ALL tüm LC_* değişkenlerini ezer. tr_TR collation'da
# [A-Za-z0-9] aralığından 'i'/'I' düşüyor, 'white' ve 'gaming' reddediliyordu.
if grep -qi '^tr_TR' < <(locale -a 2>/dev/null); then
	reset_led
	check "tr_TR'de 'white' çalışır" "255 255 255" \
		"$(LC_ALL=tr_TR.UTF-8 "$RGB" white >/dev/null 2>&1; tr -d '\n' <"$TMP/led/multi_intensity")"
	reset_led
	LC_ALL=tr_TR.UTF-8 "$RGB" save gaming >/dev/null 2>&1
	check_rc "tr_TR'de 'gaming' profili silinir" 0 env LC_ALL=tr_TR.UTF-8 "$RGB" delete gaming
else
	printf '  \033[33m—\033[0m tr_TR.UTF-8 locale yok, atlandı\n'
fi

# --- parlaklık ---------------------------------------------------------------

section "Parlaklık"
reset_led 128
"$RGB" brightness 33 >/dev/null 2>&1
check "yüzde -> ham" "84" "$(cat "$TMP/led/brightness")"
check "gidiş-dönüş kararlı" "33%" "$("$RGB" status | awk '/brightness/ {print $3}')"

# Doğrulama '+08'i kabul ediyordu ama aritmetik bağlamda 08 sekizlik sanılıyordu:
# 'brightness 08' çalışırken 'brightness +08' ölüyordu.
reset_led 0
check_rc "+08 kabul edilir" 0 "$RGB" brightness +08
check "+08 = %8" "20" "$(cat "$TMP/led/brightness")"
reset_led 255
"$RGB" brightness -10 >/dev/null 2>&1
# %100 -> %90 -> 90*255/100 = 229 (tam sayı bölmesi aşağı yuvarlar). pct_of(229)
# yine %90 verdiği için gidiş-dönüş kararlı; sürüklenme yok.
check "-10 göreli" "229" "$(cat "$TMP/led/brightness")"
check "-10 sonrası yüzde kararlı" "90%" "$("$RGB" status | awk '/brightness/ {print $3}')"
reset_led; check_rc "101 reddedilir" 1 "$RGB" brightness 101
reset_led; check_rc "harf reddedilir"  1 "$RGB" brightness abc

# --- otomatik açma ve 0 0 0 --------------------------------------------------

section "Otomatik açma"
# brightness=0 iken renk yazmak hiçbir görünür etki yaratmıyor; bu yüzden açıyoruz.
reset_led 0
"$RGB" red >/dev/null 2>&1
check "sönükken renk lambayı açar" "255" "$(cat "$TMP/led/brightness")"

# Önizleme hiçbir şeyi kalıcı kılmamalı — otomatik açma bu sözü deliyordu:
# yarıda bırakılan bir sürükleme parlaklığı kalıcı olarak değiştiriyordu.
reset_led 0
RGB_NO_SAVE=1 "$RGB" red >/dev/null 2>&1
check "RGB_NO_SAVE otomatik açmaz" "0" "$(cat "$TMP/led/brightness")"
check "RGB_NO_SAVE renk dosyası yazmaz" "yok" \
	"$( [[ -e $TMP/state/color ]] && echo var || echo yok )"

reset_led
"$RGB" red >/dev/null 2>&1
check "normal çağrı renk dosyası yazar" "255 0 0" "$(cat "$TMP/state/color")"

# Tek bir 'sudo rgb kırmızı', dosyayı root:root 0644 bırakıp kullanıcıyı kendi
# kayıtlı renginden kilitliyordu. Yeni dosya grup-yazılabilir doğmalı.
check "yeni renk dosyası grup-yazılabilir" "664" "$(stat -c '%a' "$TMP/state/color")"

# Var olan dosyanın modunu değiştirmiyoruz: sahibi kasıtlı kısıtlamış olabilir.
reset_led
"$RGB" red >/dev/null 2>&1
chmod 0600 "$TMP/state/color"
"$RGB" blue >/dev/null 2>&1
check "var olan renk dosyasının modu korunur" "600" "$(stat -c '%a' "$TMP/state/color")"

# '>' sembolik linki takip eder ve sarkan linkte hedefi OLUŞTURUR. cmd_save'de bu
# korunuyordu, save_state'te değildi: /var/lib/rgb 'video' grubuna yazılabilir
# olduğu için grup üyesi biri 'color' yokken link koyabiliyor, sonraki
# 'sudo rgb red' onu root olarak keyfi bir dosyaya yazıyordu.
reset_led
ln -s "$TMP/kurban_renk" "$TMP/state/color"
"$RGB" red >/dev/null 2>&1
check "save_state sarkan linkte hedef oluşturmaz" "yok" \
	"$( [[ -e $TMP/kurban_renk ]] && echo var || echo yok )"
reset_led
printf 'dokunma\n' >"$TMP/kurban_renk2"
ln -s "$TMP/kurban_renk2" "$TMP/state/color"
"$RGB" red >/dev/null 2>&1
check "save_state var olan linki takip etmez" "dokunma" "$(cat "$TMP/kurban_renk2")"
reset_led

# 0 0 0 sessizce kabul edilirse klavye kapkaranlık ama status '%100' der.
reset_led
check "0 0 0 uyarı basar" "uyarı-var" \
	"$( grep -q '0 0 0' < <("$RGB" 0 0 0 2>&1 >/dev/null) && echo uyarı-var || echo uyarı-yok )"

# Siyahta otomatik açma yapmak lambayı 255'e çekip GNOME kaydırıcısını %100'e
# atlatıyordu — kullanıcı sönük klavyeye bakarken sistem "tam parlaklık" diyordu.
reset_led 0
"$RGB" 0 0 0 >/dev/null 2>&1
check "0 0 0 lambayı açmaz" "0" "$(cat "$TMP/led/brightness")"
reset_led 0
"$RGB" red >/dev/null 2>&1
check "siyah olmayan renk lambayı yine açar" "255" "$(cat "$TMP/led/brightness")"

# --- profiller ---------------------------------------------------------------

section "Profiller"
reset_led 51
"$RGB" 255 0 0 >/dev/null 2>&1
"$RGB" save gaming >/dev/null 2>&1
check "save renk + parlaklık yazar" "255 0 0 51" "$(cat "$TMP/state/profiles/gaming")"
check "yeni profil grup-yazılabilir" "664" "$(stat -c '%a' "$TMP/state/profiles/gaming")"


reset_led_only 10   # profil dursun, sadece donanımı sıfırla
"$RGB" load gaming >/dev/null 2>&1
check "load rengi uygular"      "255 0 0" "$(tr -d '\n' <"$TMP/led/multi_intensity")"
check "load parlaklığı uygular" "51"      "$(cat "$TMP/led/brightness")"
# save ham parlaklığı doğrulamadan yazıyor, load onu 255'e karşı ölçüyordu:
# max_brightness > 255 olan bir LED'de kendi kaydettiğin profil yüklenemiyordu.
reset_led
printf '1000\n' >"$TMP/led/max_brightness"
printf '900\n'  >"$TMP/led/brightness"
"$RGB" 0 0 255 >/dev/null 2>&1
"$RGB" save buyuk >/dev/null 2>&1
check "büyük LED'de save ham değeri yazar" "0 0 255 900" "$(cat "$TMP/state/profiles/buyuk")"
printf '0\n' >"$TMP/led/brightness"
check_rc "büyük LED'de load kendi profilini kabul eder" 0 "$RGB" load buyuk
check "büyük LED'de load parlaklığı uygular" "900" "$(cat "$TMP/led/brightness")"
# Sınırın üstü hâlâ reddedilmeli.
printf '1 2 3 1001\n' >"$TMP/state/profiles/asiri"
check_rc "LED_MAX üstü parlaklık reddedilir" 1 "$RGB" load asiri
reset_led

# Profil adları save/load/delete üçünde de aynı doğrulamadan geçmeli. Yalnızca save
# doğrularken 'rgb delete ../../dosya' gerçekten siliyordu.
for cmd in save load delete; do
	check_rc "$cmd '../../x' reddeder" 1 "$RGB" "$cmd" ../../x
	check_rc "$cmd '..' reddeder"      1 "$RGB" "$cmd" ..
	check_rc "$cmd '-h' reddeder"      1 "$RGB" "$cmd" -h
done

# 'read -a' sondaki newline yoksa 1 döner ama diziyi doldurur. Dönüş koduna bakmak
# elle yazılmış, tamamen geçerli bir profili "okunamadı" diye reddediyordu.
reset_led
printf '0 0 255 100' >"$TMP/state/profiles/nonl"   # sonda newline YOK
check_rc "newline'sız profil yüklenir" 0 "$RGB" load nonl
check "newline'sız profil doğru renk" "0 0 255" "$(tr -d '\n' <"$TMP/led/multi_intensity")"

reset_led
printf 'bozuk veri\n' >"$TMP/state/profiles/kirik"
check_rc "bozuk profil reddedilir" 1 "$RGB" load kirik

# Bozuk profil listeden gizlenmemeli: gizlenirse kullanıcı kaybolduğunu sanır.
check "bozuk profil JSON'da rgb:null" "kirik" \
	"$("$RGB" status --json | python3 -c 'import json,sys
d = json.load(sys.stdin)
print(next((p["name"] for p in d["profiles"] if p["rgb"] is None), "YOK"))')"

# Sembolik link takibi: profil dizini video grubuna yazılabilir.
reset_led
printf 'kurban\n' >"$TMP/kurban"
ln -s "$TMP/kurban" "$TMP/state/profiles/link"
"$RGB" save link >/dev/null 2>&1
check "save sembolik linki ezmez" "kurban" "$(cat "$TMP/kurban")"
check "list sembolik linki göstermez" "" \
	"$("$RGB" list | grep -c '^  link ' | tr -d '0')"

# Hayalet profil: hedefi olmayan bir sembolik link. '[[ -e ]]' linki takip ettiği
# için sarkan linkte YANLIŞ dönüyordu ve 'delete' "profil yok" diyordu — list
# gizliyor, load reddediyor, delete bulamıyor: CLI'dan hiç kurtulunamayan bir
# dosya. 'rm' linkin kendisini siler, hedefine dokunmaz.
reset_led
ln -s /nonexistent/hedef "$TMP/state/profiles/hayalet"
check_rc "sarkan sembolik profil silinebilir" 0 "$RGB" delete hayalet
check "sarkan link gerçekten silindi" "yok" \
	"$([[ -e $TMP/state/profiles/hayalet || -L $TMP/state/profiles/hayalet ]] \
		&& echo var || echo yok)"
# Karşı kontrol: gerçekten olmayan profil hâlâ hata vermeli. '-L' eklerken
# koşulun tamamen doğruya kaymadığını bu doğruluyor.
check_rc "olmayan profil silinemez" 1 "$RGB" delete hicyok
# Silme, linkin hedefine dokunmamalı.
reset_led
printf 'kurban2\n' >"$TMP/kurban2"
ln -s "$TMP/kurban2" "$TMP/state/profiles/link2"
"$RGB" delete link2 >/dev/null 2>&1
check "silme linkin hedefini silmez" "kurban2" "$(cat "$TMP/kurban2")"

# Bozuk profil hatası dosya İÇERİĞİNİ basmamalı, yalnızca yolunu. 'sudo rgb load'
# ile çalıştırıldığında TOCTOU penceresini kazanan biri root'un okuyabildiği bir
# dosyanın satırını hata çıktısına düşürebiliyordu (cmd_restore aynı kararı çoktan
# vermişti). Teşhis kaybı yok: yol mesajda.
reset_led
printf 'gizli-sir-satiri\n' >"$TMP/state/profiles/sizinti"
check "bozuk profil hatası içeriği basmaz" "" \
	"$("$RGB" load sizinti 2>&1 | grep -F 'gizli-sir-satiri')"
check "bozuk profil hatası yolu basar" "1" \
	"$("$RGB" load sizinti 2>&1 | grep -cF "$TMP/state/profiles/sizinti")"
printf '0 0 255 abc\n' >"$TMP/state/profiles/brisiz"
check "geçersiz parlaklık hatası içeriği basmaz" "" \
	"$("$RGB" load brisiz 2>&1 | grep -F 'abc')"
rm -f "$TMP/state/profiles/sizinti" "$TMP/state/profiles/brisiz"

# --- mutasyon testinde yakalanmayan boşluklar --------------------------------
# Aşağıdakilerin hepsi kodda doğru davranıyordu ama hiçbir test kontrol etmiyordu:
# ilgili satır silindiğinde 68 testin hepsi geçiyordu.

# 'rgb list' geçersiz adlı düz dosyayı göstermemeli; aksi halde listede görünen bir
# profili 'rgb load' reddediyor ve CLI ile arayüz farklı liste gösteriyor.
reset_led
printf '1 2 3\n' >"$TMP/state/profiles/ge çersiz"
check "list geçersiz adı göstermez" "" \
	"$("$RGB" list | grep -F 'ge çersiz')"
check "load geçersiz adı reddeder" "1" \
	"$( "$RGB" load 'ge çersiz' >/dev/null 2>&1; echo $? )"

# JSON tarafında da aynı süzgeç olmalı: symlink profil arayüzde hayalet satır
# oluşturuyor ve hedef dosyanın ilk satırı okunuyordu.
reset_led
printf 'gizli\n' >"$TMP/gizli_dosya"
ln -s "$TMP/gizli_dosya" "$TMP/state/profiles/link"
check "status --json sembolik profili listelemez" "yok" \
	"$("$RGB" status --json | python3 -c 'import json,sys
p=[x["name"] for x in json.load(sys.stdin)["profiles"]]
print("var" if "link" in p else "yok")')"

# multi_index 3 kanaldan azsa sysfs'e eksik değer yazılıyordu (sürücü 3 bekliyor).
reset_led
printf 'red green\n' >"$TMP/led/multi_index"
check_rc "eksik kanallı multi_index reddedilir" 1 "$RGB" red

# Bu ikisi 'unbound variable' ve 'division by 0' ile ham bash hatası veriyordu.
reset_led
printf 'xx\n' >"$TMP/led/brightness"
check_rc "harf içeren brightness reddedilir" 1 "$RGB" status
reset_led
printf '0\n' >"$TMP/led/max_brightness"
check_rc "max_brightness=0 reddedilir" 1 "$RGB" status

# Fazladan argüman her dalda reddedilmeli; eskiden yalnızca 'status' bakıyordu ve
# 'rgb 255 0 0 50' yazan kullanıcı dördüncü sayıyı parlaklık sanıyordu.
reset_led
check_rc "renkte fazladan argüman reddedilir"     1 "$RGB" 255 0 0 50
check_rc "brightness'ta fazladan argüman reddedilir" 1 "$RGB" brightness 50 9
check_rc "save'de fazladan argüman reddedilir"    1 "$RGB" save p fazla
check_rc "on'da fazladan argüman reddedilir"      1 "$RGB" on fazla
# 'her dalda' bir süre yalnızca check_argc'nin yorumunda geçerliydi: help ve
# --version denetimin dışında kalmıştı. 'rgb help save' komut başına yardım varmış
# gibi genel yardımı basıp rc=0 dönüyordu.
check_rc "help'te fazladan argüman reddedilir"    1 "$RGB" help save
check_rc "--version'da fazladan argüman reddedilir" 1 "$RGB" --version fazla
check_rc "help argümansız yine çalışır"           0 "$RGB" help
check_rc "--version argümansız yine çalışır"      0 "$RGB" --version

# Baştan sıfırlı değerler sekizlik sanılıyordu: 'rgb status --json' GEÇERSİZ JSON
# üretiyordu ("rgb":[08,09,010]) ve arayüz hata sayfasına düşüyordu.
reset_led
printf '08 09 10 100\n' >"$TMP/state/profiles/sifirli"
"$RGB" load sifirli >/dev/null 2>&1
check "baştan sıfırlı profil normalize edilir" "8 9 10" \
	"$(tr -d '\n' <"$TMP/led/multi_intensity")"
# 'rgb list' aynı profili ham gösteriyordu: load '8 9 10' uygularken liste
# '08 09 10' diyordu, yani aynı profilin üç ayrı yüzü vardı (list / load / --json).
check "list baştaki sıfırları düşürür" "sifirli 8 9 10 100" \
	"$("$RGB" list | awk '/^  sifirli/ {$1=$1; print}')"
# Sayı olmayan alan olduğu gibi kalmalı: bozuk profil listede gizlenmiyor, o karar
# bilinçli (ARCHITECTURE.md §7). Normalizasyon onu yutmamalı.
printf 'kirikdeger\n' >"$TMP/state/profiles/bozukliste"
check "list sayı olmayan alanı olduğu gibi basar" "bozukliste kirikdeger" \
	"$("$RGB" list | awk '/^  bozukliste/ {$1=$1; print}')"
rm -f "$TMP/state/profiles/bozukliste"
check "baştan sıfırlı değerde JSON geçerli" "ok" \
	"$("$RGB" status --json | python3 -c 'import json,sys; json.load(sys.stdin); print("ok")' 2>/dev/null)"

# Yukarıdaki vaka yalnızca multi_intensity'ye bakıyordu ve stderr'i yutuyordu — bu
# yüzden normalizasyonun SADECE order_channels'da yapıldığını, apply_color'ın ham
# dizeyi to_hex ve save_state'e geçirmeye devam ettiğini gizliyordu. Ölçülen:
#   rgb: line 484: printf: 08: invalid octal number   <- kullanıcıya ham bash hatası
#   renk: 08 09 10  (#00000a)                         <- hex YANLIŞ (#08090a olmalı)
#   /var/lib/rgb/color -> "08 09 10"                  <- boot'ta aynı hata tekrar
# Testin dar olması hatanın kendisi kadar önemli: dar test hatayı korur.
reset_led
printf '08 09 10 100\n' >"$TMP/state/profiles/sifirli"
check "baştan sıfırlı profil ham bash hatası basmaz" "" \
	"$("$RGB" load sifirli 2>&1 >/dev/null | grep -F 'invalid octal number')"
check "baştan sıfırlı profilde hex doğru" "1" \
	"$("$RGB" load sifirli 2>/dev/null | grep -c '#08090a')"
check "baştan sıfırlı profil durum dosyasına normalize yazılır" "8 9 10" \
	"$(cat "$TMP/state/color")"

# Aynı asimetri parlaklıkta: valid_brightness_raw '08'i (10# ile) kabul ediyor ama
# set_brightness_raw ham belirteci aritmetiğe sokuyordu. Sonuç iki ham bash hatası
# ve HİÇ kırpılmamış bir değerin sysfs'e yazılması — kırpma iki satır da atlanıyor.
reset_led
printf '255 0 0 08\n' >"$TMP/state/profiles/bri08"
check "baştan sıfırlı parlaklık ham bash hatası basmaz" "" \
	"$("$RGB" load bri08 2>&1 >/dev/null | grep -F 'value too great for base')"
check "baştan sıfırlı parlaklık normalize edilir" "8" "$(cat "$TMP/led/brightness")"

# multi_index'te tanınmayan kanal adı sessizce 0 sayılıyor, uydurma renk basılıyordu.
reset_led
printf 'red green mavi\n' >"$TMP/led/multi_index"
check_rc "tanınmayan kanal adı reddedilir" 1 "$RGB" status
reset_led

# --- dil ---------------------------------------------------------------------

section "Dil"

# Bu bölümdeki her çağrı RGB_LANG ve LC_* değişkenlerini kendi eliyle kuruyor:
# paketin başında RGB_LANG=en sabitlenmiş durumda ve geliştiricinin kabuğunda
# LC_ALL ayarlı olabilir — LC_ALL, LANG'ı ezdiği için "LANG=tr" senaryosu onunla
# birlikte sessizce yanlış şeyi test ederdi.
lang_run() {  # lang_run <RGB_LANG ya da '-'> <LANG> <argümanlar...>
	local want=$1 loc=$2; shift 2
	if [[ $want == - ]]; then
		env -u RGB_LANG -u LC_ALL -u LC_MESSAGES LANG="$loc" "$RGB" "$@"
	else
		env -u LC_ALL -u LC_MESSAGES RGB_LANG="$want" LANG="$loc" "$RGB" "$@"
	fi
}

reset_led
mkdir -p "$TMP/config"
rm -f "$TMP/config/config"

check "RGB_LANG=en İngilizce basar" "1" \
	"$(lang_run en tr_TR.UTF-8 status | grep -c '^brightness')"
check "RGB_LANG=tr Türkçe basar" "1" \
	"$(lang_run tr en_US.UTF-8 status | grep -c '^parlaklık')"

# Yapılandırma dosyası olmadığında sistem dili belirler. GitHub'dan indiren
# yabancının İngilizce görmesinin tek dayanağı bu satır.
check "ayar yokken LANG=tr -> Türkçe" "1" \
	"$(lang_run - tr_TR.UTF-8 status | grep -c '^parlaklık')"
check "ayar yokken LANG=en -> İngilizce" "1" \
	"$(lang_run - en_US.UTF-8 status | grep -c '^brightness')"
check "ayar yokken LANG boş -> İngilizce" "1" \
	"$(lang_run - '' status | grep -c '^brightness')"

# Boşluklu yazım ve yorum satırı: dosyayı elle düzenleyen kullanıcı 'lang = tr'
# yazıyor ve bunun çalışmaması sessiz bir hayal kırıklığı olurdu.
printf '# rgb ayarları\nlang = tr\n' >"$TMP/config/config"
check "config lang=tr sistem dilini ezer" "1" \
	"$(lang_run - en_US.UTF-8 status | grep -c '^parlaklık')"
check "RGB_LANG config'i ezer" "1" \
	"$(lang_run en tr_TR.UTF-8 status | grep -c '^brightness')"

# Son satırda newline yoksa 'read' 1 döner ama satırı okumuştur — profillerde
# tam olarak bu durum bir hataya yol açmıştı, config_get aynı tuzağa düşmesin.
printf 'lang=tr' >"$TMP/config/config"
check "newline'sız config okunur" "1" \
	"$(lang_run - en_US.UTF-8 status | grep -c '^parlaklık')"

# 'auto' = açıkça "sistemi izle". Arayüzdeki "Sistem dili" seçeneğinin dosyada bir
# karşılığı olmalı; yoksa o seçimi kaydetmek anahtarı silmek demek olurdu.
printf 'lang=auto\n' >"$TMP/config/config"
check "lang=auto sistemi izler" "1" \
	"$(lang_run - tr_TR.UTF-8 status | grep -c '^parlaklık')"

# systemd ortamı: rgb-restore/rgb-resume 'ProtectHome=yes' ile koşuyor ve HOME
# tanımsız olabiliyor. İki ayrı şey sınanıyor, ikisi de boot'ta sessizce bozulur:
#
# 1. Komut hiç ölmemeli. CONFIG_DIR'deki '${HOME:-}' kalkarsa 'set -u' burada
#    betiği öldürür ve boot'ta renk geri yüklenmez — kullanıcının göreceği tek
#    şey klavyenin beyaz açılması, sebebi yalnızca journal'da.
# 2. Yapılandırma okunamıyor diye dil İngilizce'ye DÜŞMEZ; zincirin dördüncü
#    adımı sistem locale'i ve systemd /etc/locale.conf'taki LANG'ı sistem
#    servislerine geçiriyor. Bir zamanlar bin/rgb'de bunun tersini iddia eden
#    bir yorum vardı ("journal hep İngilizce"); boot günlüğü Türkçe basıyordu.
no_home_run() { env -u RGB_LANG -u LC_ALL -u LC_MESSAGES -u HOME \
	-u XDG_CONFIG_HOME -u RGB_CONFIG_DIR LANG="$1" "$RGB" status; }
check_rc "HOME tanımsızken komut ölmüyor" 0 no_home_run tr_TR.UTF-8
check "HOME tanımsızken sistem locale'i geçerli (tr)" "1" \
	"$(no_home_run tr_TR.UTF-8 | grep -c '^parlaklık')"
check "HOME tanımsızken sistem locale'i geçerli (en)" "1" \
	"$(no_home_run en_US.UTF-8 | grep -c '^brightness')"

# Tanınmayan değerde susup İngilizce'ye düşüyoruz. Hata verip çıkmak 'rgb restore'u
# boot'ta bozuk bir LANG yüzünden öldürebilirdi — dil bir tercih, işlev ona bağlı değil.
printf 'lang=klingon\n' >"$TMP/config/config"
check "tanınmayan dil -> İngilizce" "1" \
	"$(lang_run - tr_TR.UTF-8 status | grep -c '^brightness')"
check_rc "tanınmayan dil komutu öldürmez" 0 \
	env -u RGB_LANG LANG=tr_TR.UTF-8 "$RGB" status
rm -f "$TMP/config/config"

# Hata yolu da çevrilmeli: kullanıcının gerçekten okuduğu metinlerin çoğu die'dan
# geliyor ve yalnızca 'status' çevrilseydi bu hiç fark edilmezdi.
check "hata mesajı da çevrilir" "1" \
	"$(RGB_LED=/yok lang_run tr en_US.UTF-8 status 2>&1 | grep -c 'bulunamadı')"
check "hata mesajı İngilizce de doğru" "1" \
	"$(RGB_LED=/yok lang_run en tr_TR.UTF-8 status 2>&1 | grep -c 'not found')"

check "yardım metni Türkçe" "1" "$(lang_run tr en_US.UTF-8 help | grep -c '^PARLAKLIK')"
check "yardım metni İngilizce" "1" "$(lang_run en tr_TR.UTF-8 help | grep -c '^BRIGHTNESS')"

# Arayüz kendi dilini CLI'ınkiyle karşılaştırabilsin diye JSON'da da duruyor.
check "JSON lang alanı taşır" "tr" \
	"$(lang_run tr en_US.UTF-8 status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["lang"])')"

# --- katalog bütünlüğü (statik) ----------------------------------------------
#
# Aşağıdaki ikisi kaynağı okuyor, çalıştırmıyor. Sebebi: bir mesaj anahtarındaki
# yazım hatası ancak o hata yolu gerçekten tetiklendiğinde ortaya çıkıyor ve
# hata yollarının çoğu (izin yok, bozuk sysfs) testte bile zor kurulur. İkisi de
# bulunduğu anda çalışan bir hata değil; tam da bu yüzden yakalanması gerekiyor.

# Türkçe katalog İngilizce tabanın üstüne biniyor. Eksik bir anahtar çalışmayı
# bozmaz — o satır sessizce İngilizce kalır, yani gözle fark edilmesi zor.
en_keys=$(awk '/^\tMSG=\(/{f=1;next} f&&/^\t\)/{f=0} f' "$RGB" \
	| grep -oE '^[[:blank:]]+\[[a-z_]+\]' | tr -d '[:blank:][]' | sort)
tr_keys=$(awk '/^\tMSG\+=\(/{f=1;next} f&&/^\t\)/{f=0} f' "$RGB" \
	| grep -oE '^[[:blank:]]+\[[a-z_]+\]' | tr -d '[:blank:][]' | sort)
check "iki katalog aynı anahtarları taşır" "" "$(comm -3 <(echo "$en_keys") <(echo "$tr_keys"))"
check "katalog boş değil" "geldi" "$([[ -n $en_keys ]] && echo geldi)"

# Çağrı yerindeki her anahtar katalogda olmalı. t() bilinmeyen anahtarda
# "internal error" ile ölüyor — yani yazım hatası, kullanıcıya asıl söylemek
# istediğimiz mesaj yerine anlamsız bir iç hata gösterirdi.
used_keys=$(grep -vE '^[[:space:]]*#' "$RGB" \
	| grep -oE '(^|\|\||&&|;|\{|then|\))[[:space:]]*(die|warn|say|t)[[:space:]]+[a-z_]+' \
	| grep -oE '(die|warn|say|t)[[:space:]]+[a-z_]+$' | awk '{print $2}' | sort -u)
check "kullanılan her anahtar katalogda var" "" \
	"$(comm -23 <(echo "$used_keys") <(echo "$en_keys"))"
check "çağrı yeri taraması boş dönmedi" "geldi" "$([[ -n $used_keys ]] && echo geldi)"

# Taramanın KAPSAMI da test edilmeli, yoksa sessizce daralır ve hep yeşil kalır.
# İlk sürümde alternasyonda ')' yoktu: 'case' dallarındaki çağrılar ('*) die ...')
# hiç taranmıyordu ve oradaki bir yazım hatası kullanıcıya asıl mesaj yerine
# "internal error: unknown message key" gösterirdi — testin var oluş sebebi tam
# olarak buydu. Aşağıdaki üç anahtar yalnızca case dallarında geçiyor.
check "case dallarındaki anahtarlar da taranıyor" "3" \
	"$(echo "$used_keys" \
		| grep -cE '^(unknown_channel|status_unknown_opt|restore_unknown_opt)$')"

reset_led

# --- arayüz katalogu ve CLI ile dil eşleşmesi --------------------------------

section "Arayüz (rgb-gui)"

# gui/rgb-gui'yi modül olarak yükleyip içindeki fonksiyonları doğrudan çağırıyoruz.
# Dosya adında tire var, o yüzden düz 'import' çalışmıyor.
readonly GUI_RUN='
import importlib.util, sys
from importlib.machinery import SourceFileLoader
loader = SourceFileLoader("g", sys.argv[1])
g = importlib.util.module_from_spec(importlib.util.spec_from_loader("g", loader))
loader.exec_module(g)
exec(sys.argv[2])
'
gui_py() { python3 -c "$GUI_RUN" "$SRC/gui/rgb-gui" "$1"; }

if ! python3 -c 'import gi; gi.require_version("Adw","1")
from gi.repository import Adw
raise SystemExit(Adw.get_minor_version() < 5)' 2>/dev/null; then
	printf '  \033[33m—\033[0m python-gobject/libadwaita yok, arayüz testleri atlandı\n'
else
	# libadwaita 1.5'ten eskiyse uygulama pencere kurulmadan temiz bir mesajla çıkmalı;
	# eskiden Adw.ToolbarView'da çıplak AttributeError ile düşüyordu. notify-send
	# gerçekten çağrılmasın diye shutil.which susturuluyor.
	check "eski libadwaita'da arayüz mesajla çıkıyor (rc 1)" "1" \
		"$(RGB_LANG=en gui_py 'import sys; sys.stderr = sys.stdout; g.Adw.get_minor_version = lambda: 2; g.shutil.which = lambda c: None; print(g.main())' 2>&1 | tail -1)"
	check "eski libadwaita mesajı sürümü söylüyor" "1" \
		"$(RGB_LANG=en gui_py 'import sys; sys.stderr = sys.stdout; g.Adw.get_minor_version = lambda: 2; g.shutil.which = lambda c: None; g.main()' 2>&1 | grep -c 'found 1.2')"

	check "arayüz katalogları aynı anahtarları taşır" "[]" \
		"$(gui_py 'print(sorted(set(g.TEXTS["en"]) ^ set(g.TEXTS["tr"])))')"

	# Katalogda karşılığı olmayan bir anahtar arayüzde '[anahtar]' diye görünür —
	# çalışır ama etiket yerine anahtarı gösterir. Kaynağı tarayıp önden yakalıyoruz.
	check "arayüzde kullanılan her anahtar katalogda var" "[]" \
		"$(gui_py 'import re
src = open(sys.argv[1], encoding="utf-8").read()
used = {m.group(1) for m in re.finditer(r"_\(\s*\"([a-z_]+)\"", src)}
print(sorted(used - set(g.TEXTS["en"])))')"

	# PRESETS adları katalogdan geliyor ama _("...") biçiminde yazılmadığı için
	# yukarıdaki tarama onları görmüyor; ayrıca kontrol ediyoruz.
	check "hazır renk adları katalogda var" "[]" \
		"$(gui_py 'print(sorted({k for k, _v in g.PRESETS} - set(g.TEXTS["en"])))')"

	# Yüzde biçimi de dile bağlı: Türkçe '%70', İngilizce '70%'. Arayüzde dört
	# yerde '"%%%d" % pct' diye sabitlenmişti — kataloga taşınan onca metnin
	# arasında gözden kaçtı ve İngilizce pencerede '%70' yazıyordu, üstelik CLI
	# aynı anda '70%' basarken.
	check "yüzde biçimi dile göre değişir" "70% | %70" \
		"$(gui_py 'g.set_language("en"); a = g._("pct", 70)
g.set_language("tr"); print(a, "|", g._("pct", 70))')"
	check "arayüzde sabit yüzde biçimi kalmadı" "0" \
		"$(grep -vE '^[[:space:]]*#' "$SRC/gui/rgb-gui" | grep -cE '%%%d[^"]*" *%')"

	# Tema oturum içinde değiştirilebiliyor; do_activate onu başlangıçtaki değerden
	# değil DOSYADAN okumalı. Aksi halde uygulamayı açıkken menüden tekrar
	# başlatmak (activate mevcut örneğe iletilir) temayı eskisine geri çeviriyordu.
	printf 'theme=dark\n' >"$TMP/config/config"
	check "tema dosyadan okunur" "dark" "$(gui_py 'print(g.current_theme())')"
	printf 'theme=klingon\n' >"$TMP/config/config"
	check "tanınmayan tema -> system" "system" "$(gui_py 'print(g.current_theme())')"
	rm -f "$TMP/config/config"

	# Temanın dosyadan okunması yetmiyordu: dil yalnızca main()'de bir kez
	# kuruluyordu. Dosyayı elle 'lang=tr' yapıp menüden simgeye tekrar tıklayan
	# kullanıcıda tema değişip dil değişmiyordu — CLI Türkçe, pencere İngilizce.
	check "do_activate dili de dosyadan okur" "var" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.Application.do_activate)
print("var" if "resolve_language" in src else "yok")')"

	# Ok tuşuyla gelen renk KEY_COMMIT_MS boyunca bekliyor. Pencere o arada
	# kapanırsa (kullanıcı X'e bastı ya da dil değişimi _rebuild ile close()
	# çağırdı) bekleyen kayıt düşüyordu: LED'de yeni renk, durum dosyasında eski
	# renk, bir sonraki boot'ta 'rgb restore' eskisini geri getiriyordu. _on_close
	# artık kaydı ATMADAN ÖNCE bir kez çalıştırıyor — sıra da önemli, _closed
	# bayrağı kalkarsa kayıt bilerek atlanıyor.
	check "kapanış bekleyen klavye kaydını yazar" "sıra doğru" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.Window._on_close)
run_at = src.find("self.cli.run")
closed_at = src.find("self._closed = True")
print("sıra doğru" if 0 <= run_at < closed_at else
      "run=%d closed=%d" % (run_at, closed_at))')"

	# RGB_NO_SAVE=1 rgb-gui (hata ayıklarken tipik) ile açıldığında değişken her alt
	# sürece miras kalıyordu: hiçbir renk hiçbir zaman kalıcı olmuyor ve arayüz
	# bunu hiç belli etmiyordu. Senkron yol onu düşürmeli.
	check "arayüz miras alınan RGB_NO_SAVE'i düşürür" "yok" \
		"$(RGB_NO_SAVE=1 gui_py 'print(g.Cli._env(None).get("RGB_NO_SAVE", "yok"))')"
	# Asenkron yolun aynı ikizi: 'if no_save' tek dallıyken kalıcı çağrılar da
	# miras yoluyla kaydı atlıyordu. İki dal da açıkça kurulmalı.
	check "spawn RGB_NO_SAVE'i iki dalda da kurar" "1" \
		"$(grep -cF '"1" if no_save else "0"' "$SRC/gui/rgb-gui")"

	# --- önizleme süreçlerinin sırası ---------------------------------------
	# Throttle son değeri KUYRUK seviyesinde seçiyordu, süreç seviyesinde değil:
	# arka arkaya doğurulan iki 'rgb'den hangisinin önce sysfs'e yazacağı
	# çekirdeğin zamanlayıcısına kalıyordu. Eski değeri taşıyan süreç sonra
	# inince LED eski adımda kalıp durum dosyası yeniye geçiyordu.
	#
	# Sahte 'rgb': ilk argümanı gecikmeyi belirliyor, sonra adını günlüğe yazıyor.
	# Gerçek yarışı beklemek yerine tersini garanti ediyoruz — 'yavas' 0.3 sn
	# uyuyor, yani sırasız bir uygulamada kesinlikle sonuncu yazar.
	mkdir -p "$TMP/gui"
	cat >"$TMP/gui/rgb" <<-'FAKE'
		#!/usr/bin/env bash
		[[ $1 == yavas ]] && sleep 0.3
		printf '%s\n' "$1" >>"$GUI_LOG"
		exit 0
	FAKE
	chmod 755 "$TMP/gui/rgb"
	gui_race() {
		rm -f "$TMP/gui/log"
		GUI_LOG=$TMP/gui/log RGB_BIN=$TMP/gui/rgb gui_py "$1"
	}

	# Sıra: 'yavas' önce doğduysa önce yazmalı. Aradaki 'orta' atılıyor —
	# son değer kazanıyor, ama süreç seviyesinde.
	check "önizleme süreçleri sırayla iniyor" "yavas hizli" \
		"$(gui_race 'from gi.repository import GLib
import os
c = g.Cli()
loop = GLib.MainLoop()
for a in ("yavas", "orta", "hizli"):
    c.spawn([a], no_save=True, on_error=lambda m: None, key="color")
GLib.timeout_add(1500, lambda: (loop.quit(), False)[1])
loop.run()
print(open(os.environ["GUI_LOG"]).read().replace(chr(10), " ").strip())')"

	# Farklı anahtarlar birbirini beklemez: renk önizlemesi parlaklığı
	# kuyruğa almamalı, ikisi ayrı sysfs değeri yazıyor.
	check "farklı anahtarlar birbirini bloklamaz" "hizli yavas" \
		"$(gui_race 'from gi.repository import GLib
import os
c = g.Cli()
loop = GLib.MainLoop()
c.spawn(["yavas"], no_save=True, on_error=lambda m: None, key="color")
c.spawn(["hizli"], no_save=False, on_error=lambda m: None, key="brightness")
GLib.timeout_add(1500, lambda: (loop.quit(), False)[1])
loop.run()
print(open(os.environ["GUI_LOG"]).read().replace(chr(10), " ").strip())')"

	# Bırakma anı: kalıcı yazımdan önce settle() uçandaki önizlemeyi bekler ve
	# bekleyeni atar. Beklemezse kalıcı değer yazıldıktan SONRA önizleme iniyor.
	check "settle önizlemeyi bekler, bekleyeni atar" "yavas kalici" \
		"$(gui_race 'from gi.repository import GLib
import os
c = g.Cli()
c.spawn(["yavas"], no_save=True, on_error=lambda m: None, key="color")
c.spawn(["atilacak"], no_save=True, on_error=lambda m: None, key="color")
c.settle("color")
open(os.environ["GUI_LOG"], "a").write("kalici" + chr(10))
loop = GLib.MainLoop()
GLib.timeout_add(600, lambda: (loop.quit(), False)[1])
loop.run()
print(open(os.environ["GUI_LOG"]).read().replace(chr(10), " ").strip())')"

	# Renk kalıcı yazımı settle'sız yapılırsa yukarıdaki yarış geri gelir.
	check "_on_color_committed settle çağırıyor" "var" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.Window._on_color_committed)
print("var" if "settle" in src else "yok")')"
	check "_on_close settle çağırıyor" "var" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.Window._on_close)
print("var" if "settle" in src else "yok")')"

	# _open_preferences bir süre koşulsuzdu ve doğru çalışıyor görünüyordu, çünkü
	# _rebuild'in tek çağıranı tercihler diyaloğuydu. do_activate da buraya girince
	# hiç açılmamış bir tercihler penceresi kendiliğinden açılıyordu.
	check "yeniden kurma tercihleri yalnız açıksa geri açar" "koşullu" \
		"$(gui_py 'import inspect, re
src = inspect.getsource(g.Window._rebuild)
m = re.search(r"^(\s*)new\._open_preferences\(\)", src, re.M)
print("koşullu" if m and len(m.group(1)) > 8 else "koşulsuz")')"

	# Çark iki eksenli ama AT-SPI'nın iki eksenli değer rolü yok: VALUE_NOW yalnız
	# tonu izliyor, doygunluğu taşıyan şey VALUE_TEXT. Yani wheel_value'dan bir
	# ekseni düşürmek görünürde zararsız bir sadeleştirme ama doygunluğu ekran
	# okuyucudan tamamen koparır — geri kalan hiçbir test bunu görmez.
	check "çark seslendirmesi iki ekseni de taşır" "2 eksen" \
		"$(gui_py 'g.set_language("en"); t = g._("wheel_value", 210, 80)
print("2 eksen" if "210" in t and "80" in t else t)')"

	# Yapılandırma yolu iki tarafta AYNI olmalı. Ayrışırsa arayüzdeki dil seçimi
	# kaydedilir ama komut onu hiç görmez — kullanıcı için "ayar tutmuyor" demek.
	check "config yolu CLI ile aynı" "eşit" \
		"$( cli_path=$("$RGB" help | grep -oE '/[^[:space:]:]*/config' | head -1)
		    gui_path=$(gui_py 'print(g.CONFIG_FILE)')
		    [[ $cli_path == "$gui_path" ]] && echo eşit || echo "CLI=$cli_path GUI=$gui_path" )"

	# Asıl mesele: aynı girdide iki taraf aynı dile varmalı. Ayrışırlarsa pencere
	# Türkçe, komutun bastığı hata İngilizce olurdu (ya da tersi).
	mismatch=''
	for combo in "- - tr_TR.UTF-8" "- - en_US.UTF-8" "- - " \
	             "- tr en_US.UTF-8" "- en tr_TR.UTF-8" "- auto tr_TR.UTF-8" \
	             "- klingon tr_TR.UTF-8" "tr - en_US.UTF-8" "en tr tr_TR.UTF-8"; do
		# shellcheck disable=SC2086
		set -- $combo
		envlang=$1; conflang=${2:--}; loc=${3-}
		rm -f "$TMP/config/config"
		[[ $conflang == - ]] || printf 'lang=%s\n' "$conflang" >"$TMP/config/config"
		if [[ $envlang == - ]]; then
			pre=(env -u RGB_LANG -u LC_ALL -u LC_MESSAGES "LANG=$loc")
		else
			pre=(env -u LC_ALL -u LC_MESSAGES "RGB_LANG=$envlang" "LANG=$loc")
		fi
		cli=$("${pre[@]}" "$RGB" status --json \
			| python3 -c 'import json,sys; print(json.load(sys.stdin)["lang"])')
		gui=$("${pre[@]}" python3 -c "$GUI_RUN" "$SRC/gui/rgb-gui" 'print(g.resolve_language())')
		[[ $cli == "$gui" ]] || mismatch+="[$combo -> CLI=$cli GUI=$gui]"
	done
	check "CLI ve arayüz aynı dile varır" "" "$mismatch"
	rm -f "$TMP/config/config"

	# --- Tur B: dış inceleme bulguları (gui/rgb-gui) -------------------------
	#
	# 10 Ağustos 2026 denetiminin arayüz bulguları. Gerekçe kodda ilgili
	# satırın yanında; buradaki yorumlar hangi vakanın neyi koruduğunu anlatır.

	# Hata 1-2: read_config/write_config yalnızca OSError yakalıyordu.
	# Yapılandırmada geçersiz bir UTF-8 baytı (bin/rgb bayt düzeyinde çalıştığı
	# için sorunsuz okuyor) UnicodeDecodeError fırlatıp arayüzü pencere açmadan
	# traceback ile öldürüyordu.
	printf 'lang=tr\n\xff\xfe bozuk bayt\n' >"$TMP/config/config"
	check "read_config bozuk UTF-8'de çökmez" "dict" \
		"$(gui_py 'print(type(g.read_config()).__name__)')"
	check "write_config bozuk UTF-8'li dosyada çökmez" "True" \
		"$(gui_py 'print(g.write_config("theme", "dark"))')"
	rm -f "$TMP/config/config"

	# Risk 1: self._prefs diyalog Esc/X ile kapanınca sıfırlanmıyordu (yalnızca
	# _rebuild'in force_close'u sıfırlıyordu). Esc -> dosyadan dil değiştir ->
	# yeniden başlat: _rebuild had_prefs=True görüp ölü diyaloğa force_close
	# yapıyor ve Tercihler kendiliğinden açılıyordu.
	check "_open_preferences diyalog kapanışını dinliyor" "var" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.Window._open_preferences)
print("var" if "_on_prefs_closed" in src else "yok")')"
	check "_on_prefs_closed self._prefs'i sıfırlıyor" "var" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.Window._on_prefs_closed)
print("var" if "self._prefs = None" in src else "yok")')"

	# Risk 2: _run()/refresh() settle("brightness") çağırmıyordu; settle yalnızca
	# "color" için kullanılıyordu. Parlaklığı sürükleyip 500 ms içinde bir hazır
	# renge tıklamak kaydırıcıyı eski değere geri sıçratıyordu (refresh() henüz
	# sysfs'e inmemiş bir async yazımdan ÖNCEki durumu okuyordu). Davranış
	# aşağıda, "_run kuyruktaki son parlaklığı ..." vakalarında sınanıyor.

	# Risk 3: _on_close bekleyen RENK kaydını boşaltıyordu ama parlaklıkta
	# yalnızca cancel() çağırıyordu; Throttle.cancel() pending'i sessizce atar.
	# _flush_throttle'ı gerçek Throttle + gerçek Cli ile, sahte bir 'self' ile
	# çağırıp davranışı uçtan uca sınıyoruz (yalnızca kaynak taraması değil).
	rm -f "$TMP/gui/log" 2>/dev/null; mkdir -p "$TMP/gui"
	check "_flush_throttle bekleyen son değeri atmadan uygular" "4,5,6 pending=yok" \
		"$(RGB_BIN=$RGB gui_py 'c = g.Cli()
t = g.Throttle(10_000, lambda v: None)
t.push((1, 2, 3))
t.push((4, 5, 6))
class FakeSelf:
    def __init__(self, cli):
        self.cli = cli
applied = []
g.Window._flush_throttle(FakeSelf(c), t, "color", applied.append)
print("%s pending=%s" % (",".join(map(str, applied[0])), "var" if t.pending is not None else "yok"))')"
	# Bekleyen değer YOKSA (zaten _fire ile işlendi ya da hiç sürüklenmedi)
	# apply_fn hiç çağrılmamalı — aksi halde klavye-kaynaklı commit ile çift
	# yazım riski doğardı (bkz. _on_close'daki gerekçe).
	check "_flush_throttle bekleyen yokken apply_fn çağırmaz" "0" \
		"$(RGB_BIN=$RGB gui_py 'c = g.Cli()
t = g.Throttle(10_000, lambda v: None)
t.push((1, 2, 3))
class FakeSelf:
    def __init__(self, cli):
        self.cli = cli
applied = []
g.Window._flush_throttle(FakeSelf(c), t, "color", applied.append)
print(len(applied))')"
	check "_on_close iki throttle'ı da flush ediyor" "2" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.Window._on_close)
print(src.count("_flush_throttle"))')"

	# Risk 4: Cli() başarısızlığı __init__'te fırlatılıyordu; main() Window
	# kurulmadan önce çöküyordu. Masaüstü girdisinden (Terminal=false) açan
	# kullanıcı ne pencere ne mesaj görüyordu — oysa 'rgb_not_found' çevrili ve
	# Gtk.Stack'te taşıyacak bir "error" sayfası zaten var. Hata artık run()/
	# spawn()'a ertelendi ki Window.refresh() zaten bildiği yoldan hata
	# sayfasına düşsün.
	check "Cli() bulunamayan komutta artık fırlatmıyor" "path_yok raises_status" \
		"$(gui_py 'orig = g.os.access
g.os.access = lambda *a, **k: False
c = g.Cli()
g.os.access = orig
out = "path_yok" if c.path is None else "path_var"
try:
    c.status()
    out += " NO_RAISE_BUG"
except g.CliError:
    out += " raises_status"
print(out)')"
	check "main() Cli()'ı artık try/except ile sarmıyor" "yok" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.main)
print("var" if "except CliError" in src else "yok")')"

	# --- aynı turun mutasyon testinde kaçan beş boşluğu ----------------------

	# spawn'ın RGB_NO_SAVE'i iki dalda kurması: mevcut vaka METNE bakıyordu
	# ('"1" if no_save else "0"' deseni), davranışa değil. Burada gerçek bir alt
	# süreç (fake rgb) ortam değişkenini kendisi okuyup günlüğe yazıyor.
	cat >"$TMP/gui/rgb_env" <<-'FAKE'
		#!/usr/bin/env bash
		printf '%s\n' "$RGB_NO_SAVE" >>"$GUI_LOG"
		exit 0
	FAKE
	chmod 755 "$TMP/gui/rgb_env"
	rm -f "$TMP/gui/log"
	check "spawn no_save=True ortamda RGB_NO_SAVE=1 kurar" "1" \
		"$(GUI_LOG=$TMP/gui/log RGB_BIN=$TMP/gui/rgb_env gui_py 'from gi.repository import GLib
import os
c = g.Cli()
loop = GLib.MainLoop()
c.spawn(["x"], no_save=True, on_error=lambda m: None, key="a")
GLib.timeout_add(300, lambda: (loop.quit(), False)[1])
loop.run()
print(open(os.environ["GUI_LOG"]).read().strip())')"
	rm -f "$TMP/gui/log"
	check "spawn no_save=False ortamda RGB_NO_SAVE=0 kurar" "0" \
		"$(GUI_LOG=$TMP/gui/log RGB_BIN=$TMP/gui/rgb_env gui_py 'from gi.repository import GLib
import os
c = g.Cli()
loop = GLib.MainLoop()
c.spawn(["x"], no_save=False, on_error=lambda m: None, key="a")
GLib.timeout_add(300, lambda: (loop.quit(), False)[1])
loop.run()
print(open(os.environ["GUI_LOG"]).read().strip())')"

	# _norm_lang'dan 'tr.' öneki düşerse test düşmüyordu — dil matrisinde
	# 'LANG=tr.UTF-8' hiç yoktu.
	check "_norm_lang 'tr.UTF-8' önekini tanır" "tr" \
		"$(gui_py 'print(g._norm_lang("tr.UTF-8"))')"
	check "_norm_lang salt 'tr' ile başlamak yetmez ('trabzon')" "en" \
		"$(gui_py 'print(g._norm_lang("trabzon"))')"

	# compose_tone açık tarafta doygunluğu düşürmeyi bırakırsa test düşmüyordu:
	# compose(h, 1.0, +0.5) çarkın ham rengini vermemeli.
	check "compose_tone açık tarafta doygunluğu düşürür" "farkli" \
		"$(gui_py 'raw = g.hsv_to_rgb255(0.5, 1.0, 1.0)
lit = g.compose_tone(0.5, 1.0, 0.5)
print("farkli" if lit != raw else "ayni")')"

	# write_config atomikliği (tmp + os.replace) kalkarsa test düşmüyordu: tam
	# o anda çalışan bir 'rgb' yarım yazılmış dosyayı okuyabilirdi.
	check "write_config atomik yazıyor (tmp + os.replace)" "var" \
		"$(gui_py 'import inspect
src = inspect.getsource(g.write_config)
print("var" if "os.replace" in src and ".tmp" in src else "yok")')"

	# parse_hex kısa hex'te '#' zorunluluğunu bırakırsa test düşmüyordu — aynı
	# kuralın CLI tarafında testi zaten var ("çıplak 3 hane reddedilir").
	check "parse_hex '#'süz kısa hex'i reddeder" "None" \
		"$(gui_py 'print(g.parse_hex("abc"))')"
	check "parse_hex '#'lü kısa hex'i kabul eder" "(170, 187, 204)" \
		"$(gui_py 'print(g.parse_hex("#abc"))')"

	# --- 24 Aralık 2026 taraması ---------------------------------------------

	# Bozuk baytta 'lines = []' deniyordu: tema seçmek dosyanın kalanını siliyordu.
	printf '# not \xff\nlang=tr\nbaska=1\n' >"$TMP/config/config"
	gui_py 'g.write_config("theme", "dark")'
	check "write_config bozuk baytlı dosyada diğer satırları korur" \
		"$(printf '# not \xff\nlang=tr\nbaska=1\ntheme=dark' | od -An -tx1)" \
		"$(printf '%s' "$(cat "$TMP/config/config")" | od -An -tx1)"
	# Okunamayan dosya "boş dosya" değildir: üzerine yazmak içeriği yok eder.
	if (( EUID != 0 )); then
		printf 'lang=tr\n' >"$TMP/config/config"; chmod 000 "$TMP/config/config"
		check "write_config okuyamadığı dosyanın üzerine yazmaz" "False" \
			"$(gui_py 'print(g.write_config("theme", "dark"))')"
		chmod 644 "$TMP/config/config"
		check "okunamayan dosyanın içeriği duruyor" "lang=tr" "$(cat "$TMP/config/config")"
	fi
	# os.replace linkin kendisini değiştiriyordu: dotfiles deposundan bağlanan
	# yapılandırma sessizce kopuyordu.
	rm -f "$TMP/config/config"; printf 'lang=tr\n' >"$TMP/dotfile"
	ln -s "$TMP/dotfile" "$TMP/config/config"
	gui_py 'g.write_config("theme", "dark")'
	check "write_config sembolik linki koparmaz" "link lang=tr theme=dark" \
		"$( [[ -L $TMP/config/config ]] && printf 'link ' ; paste -sd' ' "$TMP/dotfile")"
	rm -f "$TMP/config/config"

	# İki okuyucu aynı satırdan aynı dili çıkarmalı (ARCHITECTURE §8).
	for line in 'lang=tr        # or: en, auto' 'lang="tr"' "lang='tr'" 'lang=TR' \
			'  lang = tr  ' 'lang=tr#x' 'lang=# tr' 'lang= # tr' 'lang="tr" # x'; do
		printf '%s\n' "$line" >"$TMP/config/config"
		check "CLI ve arayüz aynı dili okur: $line" \
			"$(env -u RGB_LANG "$RGB" status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["lang"])')" \
			"$(env -u RGB_LANG python3 -c "$GUI_RUN" "$SRC/gui/rgb-gui" 'print(g.resolve_language())')"
	done
	rm -f "$TMP/config/config"

	# Terminalden açılan arayüzde 'rgb' tty'yi miras alıp sudo şifresi bekliyor,
	# senkron çağrı da pencereyi donduruyordu.
	printf '#!/bin/sh\nreadlink /proc/self/fd/0\n' >"$TMP/gui/rgb_stdin"
	chmod 755 "$TMP/gui/rgb_stdin"
	check "Cli.run stdin'i miras vermez" "/dev/null" \
		"$(RGB_BIN=$TMP/gui/rgb_stdin gui_py 'print(g.Cli().run().strip())' < <(sleep 1))"

	# settle bekleyen parlaklığı atıyordu ve komuttan SONRA çağrılıyordu: 80 seçip
	# hemen profil yükleyen kullanıcıda donanım 40'ta kalıyordu.
	# $* ve $GUI_LOG sahte betiğin içinde genişlemeli, burada değil.
	# shellcheck disable=SC2016
	printf '#!/bin/sh\nsleep 0.1\necho "$*" >>"$GUI_LOG"\n' >"$TMP/gui/rgb_yavas"
	chmod 755 "$TMP/gui/rgb_yavas"
	readonly FAKE_WIN='
class W:
    _closed = False
    _key_commit_source = None
    def __init__(self):
        self.cli = g.Cli()
        spawn = lambda pct: self.cli.spawn(["brightness", str(pct)], False, print, "brightness")
        self.bri_throttle = g.Throttle(10_000, spawn)
        self.color_throttle = g.Throttle(10_000, lambda v: None)
    def refresh(self): pass
    def _toast(self, m): pass
    def _current_rgb(self): return (1, 2, 3)
    def __getattr__(self, n): return getattr(g.Window, n).__get__(self)
w = W()
'
	rm -f "$TMP/gui/log"
	GUI_LOG=$TMP/gui/log RGB_BIN=$TMP/gui/rgb_yavas gui_py "$FAKE_WIN"'
w.bri_throttle.push(40)
w.bri_throttle.fn(80)
w._run(lambda: w.cli.run("load", "x"))'
	check "_run kuyruktaki son parlaklığı komuttan önce uygular" \
		"brightness 40,brightness 80,load x" "$(paste -sd, "$TMP/gui/log")"
	rm -f "$TMP/gui/log"
	GUI_LOG=$TMP/gui/log RGB_BIN=$TMP/gui/rgb_yavas gui_py "$FAKE_WIN"'
w.bri_throttle.push(40)
w.bri_throttle.push(80)
w._run(lambda: w.cli.run("load", "x"))'
	check "_run zamanlayıcıdaki son parlaklığı komuttan önce uygular" \
		"brightness 40,brightness 80,load x" "$(paste -sd, "$TMP/gui/log")"
	# Klavye kaydı 300 ms sonra ateşlenip yüklenen profilin üstüne yazmamalı.
	rm -f "$TMP/gui/log"
	GUI_LOG=$TMP/gui/log RGB_BIN=$TMP/gui/rgb_yavas gui_py "$FAKE_WIN"'
w._key_commit_source = g.GLib.timeout_add(60_000, lambda: False)
w._run(lambda: w.cli.run("load", "x"))
assert w._key_commit_source is None'
	check "_run bekleyen klavye kaydını komuttan önce yazar" "1 2 3,load x" \
		"$(paste -sd, "$TMP/gui/log")"

	# Kaydırıcı kesirli değer üretiyor; aynı yüzde tekrar tekrar komut doğuruyordu.
	check "aynı yüzde ikinci kez komut doğurmaz" "[45, 46]" \
		"$(gui_py 'out = []
class S:
    def __init__(self, v): self.v = v
    def get_value(self): return self.v
class W:
    _updating = False
    _bri_last = None
    class bri_label: set_label = staticmethod(lambda t: None)
    class bri_throttle: push = staticmethod(out.append)
for v in (44.8, 45.1, 45.3, 45.9):
    g.Window._on_brightness_changed(W, S(v))
print(out)')"

	# Adw.Toast ve StatusPage metni Pango işaretlemesi sayıyor: 'a&b' ve
	# '<profil-adı>' ayrıştırılamayıp mesajı boş bırakıyordu.
	check "toast işaretlemeyi kapatır, hata sayfası kaçırır" "var var" \
		"$(gui_py 'import inspect
print("var" if "use_markup=False" in inspect.getsource(g.Window._toast) else "yok",
      "var" if "markup_escape_text" in inspect.getsource(g.Window.refresh) else "yok")')"

	# Adsız kaydırıcı/girdi ekran okuyucuda yalnızca "kaydırıcı", "metin" diye okunur.
	check "kaydırıcı ve girdilerin erişilebilir adı var" "[]" \
		"$(gui_py 'src = open(sys.argv[1], encoding="utf-8").read()
want = {"bri_scale": "brightness_heading", "hex_entry": "hex_label", "profile_entry": "profile_name"}
print([w for w, k in want.items() if "set_accessible_label(self.%s, _(\"%s\"))" % (w, k) not in src])')"

	# ToneBar duyuruyordu, çark duyurmuyordu: fareyle seçilen renk AT-SPI'da bayattı.
	check "çark fareyle de değeri duyurur" "var" \
		"$(gui_py 'import inspect
print("var" if "_announce()" in inspect.getsource(g.ColorWheel._set_from_point) else "yok")')"
fi

reset_led

# --- restore -----------------------------------------------------------------

section "Restore"
reset_led
printf '0 255 0\n' >"$TMP/state/color"
"$RGB" restore >/dev/null 2>&1
check "restore rengi geri yükler" "0 255 0" "$(tr -d '\n' <"$TMP/led/multi_intensity")"

reset_led 77
printf '0 255 0\n' >"$TMP/state/color"
"$RGB" restore >/dev/null 2>&1
check "restore parlaklığa dokunmaz" "77" "$(cat "$TMP/led/brightness")"

# Root olarak çalışan servis sembolik linkin hedefini okumamalı, FIFO'da asılmamalı.
reset_led
rm -f "$TMP/state/color"; ln -s /etc/hostname "$TMP/state/color"
"$RGB" restore >/dev/null 2>&1
check "restore sembolik linki atlar" "10 20 30" "$(tr -d '\n' <"$TMP/led/multi_intensity")"

reset_led
rm -f "$TMP/state/color"; mkfifo "$TMP/state/color" 2>/dev/null
if [[ -p $TMP/state/color ]]; then
	timeout 5 "$RGB" restore >/dev/null 2>&1
	check_rc "restore FIFO'da asılmaz" 0 timeout 5 "$RGB" restore
fi

reset_led; check_rc "restore --bekle yazım hatası yakalanır" 1 "$RGB" restore --bekle

# Dizinde yalnızca süzülen dosyalar varken başlık basılıp altı boş kalıyordu.
reset_led
ln -s /yok "$TMP/state/profiles/hayalet"
check "yalnız geçersiz profil varken 'henüz yok' basılır" "1" \
	"$("$RGB" list | grep -c 'none yet')"

reset_led; check_rc "random geçerli bir renk uygular" 0 "$RGB" random
check "random tam doygun: bir kanal 255, bir kanal 0" "var" \
	"$( [[ " $(cat "$TMP/led/multi_intensity") " == *" 255 "* && " $(cat "$TMP/led/multi_intensity") " == *" 0 "* ]] && echo var || echo yok )"

# --- JSON --------------------------------------------------------------------

section "JSON"
reset_led
# $0 bilerek tek tırnak içinde: genişlemesi gereken yer alt kabuk, burası değil.
# Yol ayrı argüman olarak geçiyor ki içinde boşluk olan bir $SRC bölünmesin.
# shellcheck disable=SC2016
check_rc "status --json geçerli JSON" 0 \
	bash -c '"$0" status --json | python3 -m json.tool >/dev/null' "$RGB"

# multi_intensity doğrulanmadan JSON'a giriyordu: uydurma alanlar enjekte edilebiliyordu.
reset_led
printf '1],"pwn":[9 2 3\n' >"$TMP/led/multi_intensity"
check_rc "bozuk multi_intensity reddedilir" 1 "$RGB" status --json

reset_led
check_rc "status --json fazla argümanı reddeder" 1 "$RGB" status --json fazla
check_rc "status bilinmeyen seçeneği reddeder"   1 "$RGB" status --jsonn

# $LED yolundaki kontrol karakteri JSON'u geçersiz kılıyordu (json_escape'in \uXXXX
# dalı). Eskiden burada yalnızca kullanılmayan bir 'mkdir' vardı; yorum bir testi
# anlatıyordu ama test yoktu.
CRLED="$TMP/kontrol"$'\n'"karakter"
mkdir -p "$CRLED"
cp "$TMP/led/max_brightness" "$TMP/led/brightness" "$TMP/led/multi_index" \
   "$TMP/led/multi_intensity" "$CRLED/"
check "kontrol karakterli LED yolu geçerli JSON verir" "ok" \
	"$(RGB_LED="$CRLED" "$RGB" status --json \
		| python3 -c 'import json,sys; json.load(sys.stdin); print("ok")' 2>/dev/null)"

reset_led
check "JSON sürüm alanı taşır" "1.3.1" \
	"$("$RGB" status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"

# --- Tur A: dış inceleme bulguları --------------------------------------------
#
# 10 Ağustos 2026 denetiminin dokuz davranış/tutarlılık bulgusu artı mutasyon
# testinde kaçan üç boşluk. Düzeltmelerin gerekçesi kodda ilgili satırın
# yanında duruyor; buradaki yorumlar yalnızca hangi vakanın neyi koruduğunu
# anlatıyor.

section "Tur A: dış inceleme bulguları"

# 1. config_get satır sonu yorumunu desteklemiyordu: yardım metninin kendi
#    örneği 'lang=en   # or: tr, auto' kopyalanıp 'tr' yapılınca sessizce
#    İngilizce'ye düşüyordu.
reset_led
printf 'lang=tr        # or: en, auto\n' >"$TMP/config/config"
check "satır sonu yorumu atılır" "1" \
	"$(lang_run - en_US.UTF-8 status | grep -c '^parlaklık')"

# '#' yalnızca boşlukla ÖNCELENDİĞİNDE yorum sayılmalı — koşulsuz kesmek
# ileride 'color=#ff0000' gibi bir değeri sessizce boşaltırdı. Doğrudan
# 'color' anahtarı yok; aynı huniden geçen 'lang' üzerinden kanıtlanıyor:
# boşluksuz '#' kırpılmazsa değer 'tr#comment' olur, tanınmayan sayılıp
# İngilizce'ye düşer.
printf 'lang=tr#comment\n' >"$TMP/config/config"
check "boşluksuz '#' yorum sayılmaz" "1" \
	"$(lang_run - tr_TR.UTF-8 status | grep -c '^brightness')"

printf 'lang="tr"\n' >"$TMP/config/config"
check "çift tırnaklı değer soyulur" "1" \
	"$(lang_run - en_US.UTF-8 status | grep -c '^parlaklık')"
printf "lang='tr'\n" >"$TMP/config/config"
check "tek tırnaklı değer soyulur" "1" \
	"$(lang_run - en_US.UTF-8 status | grep -c '^parlaklık')"
printf 'lang=TR\n' >"$TMP/config/config"
check "büyük harfli değer küçültülür" "1" \
	"$(lang_run - en_US.UTF-8 status | grep -c '^parlaklık')"
rm -f "$TMP/config/config"

# 2. status --json'da "brightness":null iki anlama geliyordu: "alan yok"
#    (yüklenebilir profil) ve "alan geçersiz" (load rc=1). Şimdi alan VARSA
#    ama geçersizse rgb VE brightness ikisi de null; alan YOKSA yalnızca
#    brightness null, rgb dolu kalır.
reset_led
printf '255 0 0 999\n' >"$TMP/state/profiles/brigecersiz"
check "geçersiz 4. alanlı profilde rgb:null" "null" \
	"$("$RGB" status --json | python3 -c 'import json,sys
d=json.load(sys.stdin)
p=next(x for x in d["profiles"] if x["name"]=="brigecersiz")
print("null" if p["rgb"] is None else p["rgb"])')"
check "geçersiz 4. alanlı profilde brightness:null" "null" \
	"$("$RGB" status --json | python3 -c 'import json,sys
d=json.load(sys.stdin)
p=next(x for x in d["profiles"] if x["name"]=="brigecersiz")
print("null" if p["brightness"] is None else p["brightness"])')"
rm -f "$TMP/state/profiles/brigecersiz"

printf '10 20 30\n' >"$TMP/state/profiles/parlaksiz"
check "parlaklık alanı yok profilde rgb dolu kalır" "10,20,30" \
	"$("$RGB" status --json | python3 -c 'import json,sys
d=json.load(sys.stdin)
p=next(x for x in d["profiles"] if x["name"]=="parlaksiz")
print(",".join(map(str,p["rgb"])))')"
check "parlaklık alanı yok profilde brightness:null (yüklenebilir)" "null" \
	"$("$RGB" status --json | python3 -c 'import json,sys
d=json.load(sys.stdin)
p=next(x for x in d["profiles"] if x["name"]=="parlaksiz")
print("null" if p["brightness"] is None else p["brightness"])')"
rm -f "$TMP/state/profiles/parlaksiz"

# 3. cmd_load 'apply_color ... 0' çağırıyordu: otomatik açmanın belgelenmemiş
#    üçüncü istisnası. 3 alanlı (parlaklıksız) bir profil sönük lambada
#    yüklenince renk yazılıyor, lamba açılmıyordu — ARCHITECTURE §3'teki
#    "en sinsi tuzak".
reset_led 0
printf '10 20 30\n' >"$TMP/state/profiles/uconlu"
"$RGB" load uconlu >/dev/null 2>&1
check "parlaklık alanı olmayan profil sönük lambayı açar" "255" \
	"$(cat "$TMP/led/brightness")"
rm -f "$TMP/state/profiles/uconlu"

# 4. status/list grup yazılabilir dosyaların (video grubu, §5) HAM içeriğini
#    terminale basıyordu: OSC dizisi yazan bir grup üyesi terminal başlığını
#    değiştirebiliyordu. sanitize_out basılamayan karakterleri '?' yapıyor.
reset_led
printf '\033]0;pwned\007oops\n' >"$TMP/state/color"
check "status kontrol karakterini süzer" "" \
	"$("$RGB" status 2>&1 | grep -F $'\033')"
check "status süzülmüş metni yine de basar" "1" \
	"$("$RGB" status 2>&1 | grep -c 'oops')"
reset_led
printf '\033]0;pwned\00799 0 0\n' >"$TMP/state/profiles/kontrollu"
check "list kontrol karakterini süzer" "" \
	"$("$RGB" list 2>&1 | grep -F $'\033')"
rm -f "$TMP/state/profiles/kontrollu"

# 5. profile_bri_invalid sabit "0-255" diyordu, gerçek sınır $LED_MAX.
reset_led
printf '2000\n' >"$TMP/led/max_brightness"
printf '1 2 3 5000\n' >"$TMP/state/profiles/asiriparlak"
check "parlaklık hata mesajı gerçek LED_MAX'ı basar" "1" \
	"$("$RGB" load asiriparlak 2>&1 | grep -c '0-2000')"
check "parlaklık hata mesajı sabit 255 basmaz" "" \
	"$("$RGB" load asiriparlak 2>&1 | grep -F '0-255')"
rm -f "$TMP/state/profiles/asiriparlak"

# 6. 'status' dalında argüman doğrulaması led_init'ten SONRA koşuyordu:
#    'RGB_LED=/yok rgb status --jsonn' "LED bulunamadı" diyordu, yazım
#    hatası kayboluyordu.
reset_led
check "LED yokken de yazım hatası önce yakalanır" "1" \
	"$(RGB_LED=/yok "$RGB" status --jsonn 2>&1 | grep -c 'unknown option')"
check "LED yokken yazım hatası 'LED not found' basmaz" "" \
	"$(RGB_LED=/yok "$RGB" status --jsonn 2>&1 | grep -F 'LED not found')"

# 7. led_init/cur_brightness/read_color 'read'in dönüş kodunu hata sayıyordu;
#    son satırda newline yoksa 'read' 1 döner ama değeri okumuştur.
reset_led
printf '255' >"$TMP/led/max_brightness"
check_rc "newline'sız max_brightness okunur" 0 "$RGB" status
reset_led
printf 'red green blue' >"$TMP/led/multi_index"
check_rc "newline'sız multi_index okunur" 0 "$RGB" status
reset_led
printf '128' >"$TMP/led/brightness"
check_rc "newline'sız brightness okunur" 0 "$RGB" status
reset_led
printf '10 20 30' >"$TMP/led/multi_intensity"
check_rc "newline'sız multi_intensity okunur" 0 "$RGB" status

# 8. 'rgb brightness off' çalışıyordu ama hiçbir yardım metninde geçmiyordu.
reset_led 255
"$RGB" brightness off >/dev/null 2>&1
check "brightness off sıfıra çeker" "0" "$(cat "$TMP/led/brightness")"
check "yardım metninde 'off' var (İngilizce)" "1" \
	"$(lang_run en tr_TR.UTF-8 help | grep -c 'min|off')"
check "yardım metninde 'off' var (Türkçe)" "1" \
	"$(lang_run tr en_US.UTF-8 help | grep -c 'min|off')"

# 9. valid_profile_name baştaki '_'e hep izin veriyordu ama mesaj "harf/rakam
#    ile başlamalı" diyordu — regex doğruydu, mesaj yalan söylüyordu.
reset_led
"$RGB" red >/dev/null 2>&1
check_rc "alt çizgiyle başlayan profil adı kabul edilir" 0 "$RGB" save _gecerli
"$RGB" delete _gecerli >/dev/null 2>&1
check "geçersiz başlangıçlı ad hata mesajı alt çizgiden bahseder" "1" \
	"$("$RGB" save '.gizli' 2>&1 | grep -c 'underscore')"

# --- aynı turun mutasyon testinde kaçan üç boşluğu ---------------------------

# read_color içindeki valid_rgb_triplet kontrolü silinince testin geri kalanı
# hâlâ yeşildi: mevcut "bozuk multi_intensity" vakası yalnızca alan SAYISINA
# bakıyordu. 3 alanlı ama aralık dışı bir değer ("999 0 0") ayrı bir vaka ister.
reset_led
printf '999 0 0\n' >"$TMP/led/multi_intensity"
check_rc "aralık dışı multi_intensity reddedilir" 1 "$RGB" status

# write_attr'ın "sudo yalnızca /sys/class/leds altında" kısıtı silinince de
# testin geri kalanı yeşildi (rc yine 1 gelirdi, çünkü akış write_failed'e
# düşer). Ayırt edici olan mesaj metni: kısıt varken 'write_outside_sysfs',
# yokken düz 'write_failed' basılıyor — ikisi de farklı cümle.
reset_led
chmod 0444 "$TMP/led/multi_intensity"
check_rc "yazılamayan sahte LED'de sudo denenmeden hata verir" 1 "$RGB" red
check "hata mesajı sudo sınırını anlatır (sysfs dışı)" "1" \
	"$("$RGB" red 2>&1 | grep -cF '/sys/class/leds')"
chmod 0644 "$TMP/led/multi_intensity"

# cmd_restore ham "${vals[*]}" yazınca da testin geri kalanı yeşildi: durum
# dosyası baştan sıfırlıysa sysfs'e normalize edilmiş değer gitmeli.
reset_led
printf '08 09 10\n' >"$TMP/state/color"
"$RGB" restore >/dev/null 2>&1
check "restore baştaki sıfırları normalize eder" "8 9 10" \
	"$(tr -d '\n' <"$TMP/led/multi_intensity")"

reset_led

# --- paketleme ---------------------------------------------------------------

section "Paketleme"

# install.sh'ın gerçekten kurduğu dosyaların listesi. Başlıktaki yorum ve README
# tablosu elle tutuluyor, kod ise 'install -D' ile yazıyor — tek doğruluk kaynağı
# kod, o yüzden liste oradan çıkarılıyor. Süreklilik satırları (\ ile bölünmüş
# install çağrıları) önce birleştiriliyor, yoksa hedef yol ayrı satırda kalıp
# taramadan kaçıyor.
mapfile -t INSTALLED < <(
	sed -e ':a' -e '/\\$/{N;s/\\\n/ /;ta}' "$SRC/install.sh" \
		| grep -oE 'install -Dm[0-7]+ .*' | awk '{print $NF}' | sort -u
)
check_rc "kurulan dosya listesi boş dönmedi" 0 test "${#INSTALLED[@]}" -gt 0

# Kurulup kaldırılmayan dosya sessiz bir sızıntı: 'kaldırdım' diyen kullanıcının
# diskinde kalıyor ve bir dahaki kuruluma eski sürüm olarak karışıyor. Bu dalda
# eklenen bir dosya yoktu, ama listelerin ikisi de elle tutulduğu için bir sonraki
# eklemede kayma buradan görünsün. Ön ek eşleşmesi kasıtlı: uninstall
# '/usr/local/share/doc/rgb' dizinini komple siliyor, altındaki README.md'yi ayrıca
# saymıyor.
missing_rm=""
for p in "${INSTALLED[@]}"; do
	found=""
	while IFS= read -r r; do
		[[ $p == "$r" || $p == "$r"/* ]] && { found=1; break; }
	done < <(grep -oE '/(usr|etc|var)/[A-Za-z0-9._/-]+' "$SRC/uninstall.sh" | sort -u)
	[[ -n $found ]] || missing_rm+="$p "
done
check "kurulan her dosyayı uninstall.sh siliyor" "" "$missing_rm"

# install.sh'ın başlığı 'kurduğu şeyler' diye bir liste sayıyor ve
# /usr/local/share/doc/rgb/README.md orada bir süre eksik kaldı — systemd
# ünitelerinin Documentation= hedefi olmasına rağmen. Yorum yalan söylüyorsa
# okuyanı yanlış yere gönderir.
# Yalnızca yorum satırlarına bak. İlk hâli tüm dosyayı tarıyordu ve bu testi
# vakum yapıyordu: yolu kuran 'install -D' satırının kendisi zaten yolu içerdiği
# için başlıktan silinen satır hiç fark edilmiyordu (mutasyonla ölçüldü).
mapfile -t HDR < <(grep -E '^#' "$SRC/install.sh")
missing_hdr=""
for p in "${INSTALLED[@]}"; do
	grep -qF "$p" < <(printf '%s\n' "${HDR[@]}") && continue
	# Başlık rgb-{restore,resume}.service diye kısaltıyor; iki yolu da bu tek
	# satır karşılıyor, düz metin araması onu göremez.
	base=${p##*/}; stem=${base%%.*}; ext=${base#*.}
	grep -qE "\{[^}]*${stem#rgb-}[^}]*\}\.${ext}" \
		< <(printf '%s\n' "${HDR[@]}") && continue
	missing_hdr+="$p "
done
check "install.sh başlığı kurduğu her dosyayı sayıyor" "" "$missing_hdr"

# README'nin kurulum tablosu kullanıcının 'bu araç makineme ne bıraktı' sorusunun
# tek cevabı. Koddan sapması, kaldırmayı elle yapmak isteyene eksik liste vermek.
missing_readme=""
for p in "${INSTALLED[@]}"; do
	grep -qF "$p" "$SRC/README.md" || missing_readme+="$p "
done
check "README kurulum tablosu kurulan her dosyayı sayıyor" "" "$missing_readme"

# Yukarıdaki üç kontrol de TEK YÖNLÜ: INSTALLED install.sh'ın KENDİSİNDEN çıkıyor,
# yani install.sh'taki bir 'install -D...' satırı (ör. README'yi kuran satır)
# silinirse INSTALLED'dan da düşer ve hiçbir şey bunu yakalamaz — kontrol edilen
# liste ile referans aynı kaynaktan geliyor. Ters yön: README'nin KENDİ tablosundaki
# her satırın install.sh'ta karşılığı var mı, install.sh'a hiç bakmadan README'den
# çıkarılan bağımsız bir listeyle.
# shellcheck disable=SC2016
mapfile -t README_PATHS < <(
	awk '/^\| Yol \| Ne \|$/{f=1;next} f && /^\|---/{next} f && !/^\|/{f=0} f' \
		"$SRC/README.md" | grep -oE '`/[^`]+`' | tr -d '`'
)
check_rc "README kurulum tablosu boş dönmedi" 0 test "${#README_PATHS[@]}" -gt 0
missing_install=""
for p in "${README_PATHS[@]}"; do
	# İki istisna, ikisi de INSTALLED'ın kapsamı dışında ama README'de doğru
	# şekilde listeleniyor: sondaki '/' bir dizin demek ('install -d
	# /var/lib/rgb'), INSTALLED yalnızca 'install -Dm...' (dosya) satırlarını
	# kapsıyor. clevo_wmi.conf ise 'ensure_modules_load' ile düz yönlendirmeyle
	# ('printf > dosya') yazılıyor, 'install' hiç çağrılmıyor.
	[[ $p == */ ]] && continue
	[[ $p == /etc/modules-load.d/clevo_wmi.conf ]] && continue
	found=""
	for i in "${INSTALLED[@]}"; do [[ $i == "$p" ]] && { found=1; break; }; done
	[[ -n $found ]] || missing_install+="$p "
done
check "README'deki her yolun install.sh'ta gerçek bir 'install -D' satırı var" \
	"" "$missing_install"

# ~/.config/rgb --purge ile bile silinmiyor (kullanıcı tercihi, makine durumu
# değil). Bu karar doğru ama sessizdi: --purge'ü 'her şeyi temizle' sanan kullanıcı
# yeniden kurunca arayüzün eski dilde açılmasının sebebini kodda arıyordu. Karar
# artık iki yerde de yazılı; yazılı kalsın diye burada.
check_rc "uninstall korunan yapılandırmayı söylüyor" 0 \
	grep -q '\.config/rgb' "$SRC/uninstall.sh"
# Ters tırnaklar aranan desenin parçası (README'de kod biçimli yazılı), komut
# ikamesi değil — tek tırnak bu yüzden.
# shellcheck disable=SC2016
check_rc "README korunan yapılandırmayı söylüyor" 0 \
	grep -q '`~/.config/rgb`' "$SRC/README.md"

# install.sh root istiyor, yani paket onu çalıştıramıyor. Ama /etc/modules-load.d
# davranışını kaynak taramasıyla sınamak zayıf kalırdı (aynı hatayı bir kez yaptık:
# "başlık dosyayı sayıyor" testi tüm dosyayı grepleyip kendi kendini doğruluyordu).
# Onun yerine fonksiyonu dosyadan çıkarıp sahte yollarla gerçekten koşuyoruz.
#
# Sınanan hata gerçek: 'printf > dosya' biçimi, kullanıcının o dosyadaki başka
# modül satırlarını sessizce siliyordu — ve uninstall.sh bu dosyaya bilerek hiç
# dokunmadığı için kaldırma da kaybı telafi etmiyordu.
mod_fn=$(sed -n '/^ensure_modules_load() {/,/^}/p' "$SRC/install.sh")
check "ensure_modules_load install.sh'tan çıkarıldı" "geldi" \
	"$([[ -n $mod_fn ]] && echo geldi)"

MODT="$TMP/modconf"; mkdir -p "$MODT"
# 'say' install.sh'ın yardımcısı; burada çıktıyı yutan bir taklidi yeter. Yalnızca
# eval'lenen fonksiyonun içinden çağrıldığı için statik olarak "hiç çağrılmıyor"
# görünüyor (SC2329) — susturma bu yüzden, taklit gerçekten kullanılıyor.
# shellcheck disable=SC2329
run_mod() { ( say() { :; }; eval "$mod_fn"; ensure_modules_load "$1" ); }

run_mod "$MODT/yok.conf"
check "dosya yokken oluşturuluyor" "clevo_wmi" "$(cat "$MODT/yok.conf")"

printf 'some_other_module\nbir_baska\n' >"$MODT/dolu.conf"
run_mod "$MODT/dolu.conf"
check "var olan modül satırları korunuyor" "some_other_module bir_baska clevo_wmi" \
	"$(tr '\n' ' ' <"$MODT/dolu.conf" | sed 's/ $//')"

# İkinci kez çalıştırmak satırı çoğaltmamalı: kurulum idempotent.
run_mod "$MODT/dolu.conf"
check "tekrar kurulumda satır çoğalmıyor" "1" \
	"$(grep -cxE '[[:space:]]*clevo_wmi[[:space:]]*' "$MODT/dolu.conf")"
check "tekrar kurulumda diğer satırlar hâlâ yerinde" "some_other_module bir_baska clevo_wmi" \
	"$(tr '\n' ' ' <"$MODT/dolu.conf" | sed 's/ $//')"

# Yorumlanmış satır "zaten var" sayılmamalı, yoksa modül hiç yüklenmez.
printf '#clevo_wmi\n' >"$MODT/yorum.conf"
run_mod "$MODT/yorum.conf"
check "yorumlanmış satır 'var' sayılmıyor" "1" \
	"$(grep -cxE '[[:space:]]*clevo_wmi[[:space:]]*' "$MODT/yorum.conf")"

# --- bağımlılık kontrolü -----------------------------------------------------
# Aynı yöntem: dizileriyle birlikte çıkarıp sahte PATH ile koşuyoruz. Sınanan
# davranış "eksik bağımlılığı kurulum HİÇBİR ŞEY yazmadan önce söyler" — eskiden
# PyGObject kontrolü arayüz kurulduktan sonraydı ve kullanıcı "Kurulum tamam"
# ile açılmayan bir menü girdisini birlikte alıyordu.
dep_fn=$(sed -n '/^readonly DEP_REQUIRED=(/,/^}/p' "$SRC/install.sh")
check "check_deps install.sh'tan çıkarıldı" "geldi" \
	"$([[ -n $dep_fn ]] && echo geldi)"

# shellcheck disable=SC2329
run_deps() { ( say() { printf '%s\n' "$*"; }; eval "$dep_fn"; PATH=$1 check_deps ); }

check_rc "bağımlılıklar tamken geçiyor" 0 run_deps "$PATH"
# Boş PATH: 'command -v' hiçbirini bulamaz. Kabuk yerleşiği olmayan her komut
# eksik sayılmalı ve çıkış kodu 1 olmalı.
check_rc "eksik zorunlu bağımlılıkta duruyor" 1 run_deps /nonexistent
check "eksik komutlar tek tek adlandırılıyor" "6" \
	"$(run_deps /nonexistent 2>&1 | grep -c '^  - ')"
check "eksik bağımlılık paket adını söylüyor" "1" \
	"$(run_deps /nonexistent 2>&1 | grep -cF 'systemctl  (systemd)')"
# Hiçbir dosyaya dokunulmadığı mesajda açıkça yazmalı: kullanıcı yarım kurulum
# olup olmadığını bilmeden ikinci kez çalıştırmaya çekiniyor.
check "durma mesajı yarım kurulum olmadığını söylüyor" "1" \
	"$(run_deps /nonexistent 2>&1 | grep -c 'dokunmadan')"

# İsteğe bağlı olanlar DURDURMAMALI. Ayrım bilerek: arayüzü hiç istemeyip
# yalnızca CLI kullanan biri, python-gobject yok diye kurulumdan olmamalı.
DEPT="$TMP/deps"; mkdir -p "$DEPT"
for c in install getent grep modprobe systemctl udevadm; do
	printf '#!/bin/sh\nexit 0\n' >"$DEPT/$c"; chmod 755 "$DEPT/$c"
done
check_rc "isteğe bağlı bağımlılık eksikken kurulum sürüyor" 0 run_deps "$DEPT"
check "eksik isteğe bağlı bağımlılık uyarı olarak bildiriliyor" "3" \
	"$(run_deps "$DEPT" 2>&1 | grep -c "^UYARI: '")"
# Uyarı ne kaybedildiğini de söylemeli; yalnızca ad vermek kullanıcıyı
# "kurayım mı" sorusuyla baş başa bırakıyordu.
check "gdbus uyarısı sonucu anlatıyor" "1" \
	"$(run_deps "$DEPT" 2>&1 | grep -c 'GNOME kaydırıcısı')"

# check_deps sistemi DEĞİŞTİREN İLK adımdan önce koşmalı. İlk yazılan hâli
# yalnızca "arayüz kurulumundan önce mi" diye soruyordu ve çağrıyı 'ensure_
# modules_load'un arkasına taşıyan mutasyonu yeşil geçiriyordu — testin kendisi
# gerilemeyi kaçırıyordu. Şimdi ilk mutasyon satırını kod içinde arıyor, yani
# yeni bir yazma adımı eklendiğinde de geçerli kalıyor.
#
# 'modprobe' de mutasyon sayılıyor: modül yüklemek sistem durumu değiştirmek ve
# zaten DEP_REQUIRED'da, yani kontrol ondan da önce olmalı.
check "check_deps ilk yazma adımından önce" "önce" \
	"$(awk '/^check_deps \|\| exit 1$/ { d = NR }
	        !w && /^[[:space:]]*(install -D|modprobe |ensure_modules_load |rm -f \/etc|systemctl enable)/ { w = NR }
	        END { print (d && w && d < w) ? "önce" : "sonra (check_deps=" d " ilk yazma=" w ")" }' \
		"$SRC/install.sh")"

# --- Tur C: dış inceleme bulguları (paketleme) --------------------------------
#
# 10 Ağustos 2026 denetiminin install/uninstall/systemd/udev bulguları. install.sh
# ve uninstall.sh root istiyor, gerçek koşumları bu paket içinde taklit edilemiyor
# (ensure_modules_load/check_deps gibi fonksiyonlar hariç — onlar zaten yukarıda
# çıkarılıp sahte PATH ile koşuluyor) — o yüzden kalanı kaynak taraması.

section "Tur C: dış inceleme bulguları"

# Yarım durum bırakan çıkışlar: 'daemon-reload'/'control --reload' korumasızdı,
# set -e ile betiği ortasında öldürüyordu. uninstall.sh'ta bu, ünite dosyaları
# silinmiş ama udev kuralı / izinler / ikililer hiç dokunulmamış bir "kaldırdım"
# bırakıyordu; install.sh'ta udev kuralı (üniteden SONRA kuruluyor) hiç
# kurulmadan kalıyordu.
check_rc "uninstall.sh daemon-reload'ı korumasız bırakmıyor" 1 \
	grep -qxF 'systemctl daemon-reload' "$SRC/uninstall.sh"
check_rc "uninstall.sh udevadm control --reload'ı korumasız bırakmıyor" 1 \
	grep -qxF 'udevadm control --reload' "$SRC/uninstall.sh"
check_rc "install.sh systemctl daemon-reload'ı korumasız bırakmıyor" 1 \
	grep -qxF 'systemctl daemon-reload' "$SRC/install.sh"
check_rc "install.sh systemctl enable'ı korumasız bırakmıyor" 1 \
	grep -qxF 'systemctl enable rgb-restore.service rgb-resume.service >/dev/null' \
	"$SRC/install.sh"

# 'grep' DEP_REQUIRED'da yoktu: ensure_modules_load'un 'grep -qxE'si sessizce
# başarısız olup elif dalına düşüyor ve zaten var olan clevo_wmi satırını tekrar
# ekliyordu — idempotanlık listede olmayan bir komuta bağlıydı.
check "grep artık zorunlu bağımlılıklar arasında" "1" \
	"$(run_deps /nonexistent 2>&1 | grep -cF 'grep  (grep)')"

# .desktop dosyası /usr/share/applications'tan /usr/local/share/applications'a
# taşındı: ikililer zaten /usr/local/bin'de, öneki (prefix) tutarlı tutmak ve
# dağıtımın paket yöneticisiyle çakışma riskini kapatmak için. Kaldırma her iki
# yolu da temizlemeli — eski bir kurulumdan kalmış olabilir.
check_rc "install.sh .desktop'ı /usr/local/share/applications'a kuruyor" 0 \
	grep -qF '/usr/local/share/applications/dev.salih.RgbKbd.desktop' "$SRC/install.sh"
check_rc "uninstall.sh yeni .desktop yolunu siliyor" 0 \
	grep -qF '/usr/local/share/applications/dev.salih.RgbKbd.desktop' "$SRC/uninstall.sh"
check_rc "uninstall.sh eski .desktop yolunu da siliyor" 0 \
	grep -qF '/usr/share/applications/dev.salih.RgbKbd.desktop' "$SRC/uninstall.sh"

# --- aynı turun mutasyon testinde kaçan üç boşluğu ----------------------------

# 3775 -> 0775 (setgid+sticky gider) hiçbir testi düşürmüyordu. ARCHITECTURE.md
# §5 "dört savunmanın dördü de tests/run.sh'ta" diyor — sticky bit maddesinin
# kendi testi olmadan bu yalandı.
check_rc "install.sh /var/lib/rgb'yi setgid+sticky (3775) ile kuruyor" 0 \
	grep -qE 'install -d -o root -g video -m 3775 ' "$SRC/install.sh"

# Eski '99-rgb-*.rules' temizliği silinince test düşmüyordu: iki kopya kalırsa
# (bkz. udev kuralının kendi yorumu) chgrp iki kez çalışır, hangisi geçerli
# belirsizleşir.
check_rc "install.sh eski udev kural adını temizliyor" 0 \
	grep -qF 'rm -f /etc/udev/rules.d/99-rgb-kbd-backlight.rules' "$SRC/install.sh"

# --- statik çözümleme --------------------------------------------------------

section "Statik çözümleme"

readonly SHELL_SRC=(bin/rgb install.sh uninstall.sh tests/run.sh)

# 'readonly VAR=$(komut)' tek satırda: satırın çıkış kodu readonly'nin, yani her
# zaman 0. install.sh bunu yapıyordu ve 'set -e' devreye girmiyordu — cd
# başarısız olsa SRC='' kalıp kurulum kaynağı /bin/rgb sanılacaktı, yani yanlış
# dosya kurulacaktı. Sessizce yanlış şey yapmak, gürültüyle ölmekten kötü.
#
# Bu vaka shellcheck'ten bağımsız: paket shellcheck'i olmayan makinede de
# koşuyor ve o zaman regresyonu yakalayan tek şey bu.
#
# Desendeki '[^(]' şart: '=$(' aritmetik genişlemenin '=$((' başlangıcını da
# yakalıyor ve bin/rgb'deki 'local raw=$((10#$1))' satırlarını hata sanıyordu.
# Aritmetik genişlemede maskeleme sorunu yok, komut çalışmıyor.
for f in "${SHELL_SRC[@]}"; do
	check_rc "$f: readonly ile komut ikamesi aynı satırda değil" 1 \
		grep -qE '^[[:space:]]*(readonly|declare|local)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*=\$\(([^(]|$)' \
		"$SRC/$f"
done

# Aracın kendisi. CLAUDE.md'de "varsa" diye geçiyor, o yüzden yokluğu
# başarısızlık değil — ama varken temiz olmalı. Bir zamanlar değildi: SC2155
# (yukarıdaki gerçek hata), SC2179 (order_channels 'out'u dizi, json_escape
# string tanımlıyordu) ve iki bilinçli desen bir arada duruyordu. Bilinçli
# olanlar artık gerekçeli 'disable' yorumlarıyla susturuluyor, yani bu vaka
# "hiç uyarı yok"u sınayabiliyor.
if command -v shellcheck >/dev/null 2>&1; then
	for f in "${SHELL_SRC[@]}"; do
		check_rc "$f: shellcheck temiz" 0 shellcheck "$SRC/$f"
	done
else
	printf '  \033[33m-\033[0m shellcheck kurulu değil, atlandı\n'
fi

# --- özet --------------------------------------------------------------------

printf '\n'
if (( FAIL == 0 )); then
	printf '\033[32m%d test geçti\033[0m\n' "$PASS"
	exit 0
fi
printf '\033[31m%d geçti, %d BAŞARISIZ\033[0m\n' "$PASS" "$FAIL"
exit 1
