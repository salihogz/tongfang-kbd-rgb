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

readonly SRC=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
readonly RGB="$SRC/bin/rgb"
TMP=$(mktemp -d) || { echo "mktemp başarısız" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

export RGB_LED="$TMP/led" RGB_STATE_DIR="$TMP/state"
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
if locale -a 2>/dev/null | grep -qi '^tr_TR'; then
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
check "gidiş-dönüş kararlı" "%33" "$("$RGB" status | awk '/parlaklık/ {print $3}')"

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
check "-10 sonrası yüzde kararlı" "%90" "$("$RGB" status | awk '/parlaklık/ {print $3}')"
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
	"$( "$RGB" 0 0 0 2>&1 >/dev/null | grep -q '0 0 0' && echo uyarı-var || echo uyarı-yok )"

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

# --- JSON --------------------------------------------------------------------

section "JSON"
reset_led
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
check "JSON sürüm alanı taşır" "1.1.0" \
	"$("$RGB" status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"

# --- özet --------------------------------------------------------------------

printf '\n'
if (( FAIL == 0 )); then
	printf '\033[32m%d test geçti\033[0m\n' "$PASS"
	exit 0
fi
printf '\033[31m%d geçti, %d BAŞARISIZ\033[0m\n' "$PASS" "$FAIL"
exit 1
