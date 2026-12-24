#!/usr/bin/env bash
#
# rgb kurulumu. Root gerektirir:  sudo ./install.sh
#
# Kurduğu şeyler:
#   /usr/local/bin/rgb                            CLI
#   /usr/local/bin/rgb-gui                        GTK4 arayüzü
#   /usr/local/share/applications/dev.salih.RgbKbd.desktop  uygulama menüsü girdisi
#   /etc/udev/rules.d/99-z-rgb-kbd-backlight.rules  sudo'suz erişim + boot tetikleyici
#   /etc/systemd/system/rgb-{restore,resume}.service  boot ve uyanma sonrası renk
#   /var/lib/rgb/                                 kayıtlı renk ve profiller
#   /usr/local/share/doc/rgb/README.md            ünitelerin Documentation= hedefi
#   /etc/modules-load.d/clevo_wmi.conf            zincirin olmazsa olmazı
#
# Burada olmayan tek kullanıcıya ait dosya ~/.config/rgb/config (dil + tema): onu
# root yazmaz, arayüz kullanıcı adına ilk seçimde oluşturur. Kurulumun $HOME'a
# uzanması sudo ile kuran ile kullanan farklı kişiyse yanlış eve yazmak demekti.

set -euo pipefail

# Atama ile readonly ayrı: 'readonly SRC=$(cd ... )' biçiminde satırın çıkış kodu
# readonly'nin (her zaman 0), cd'nin değil. set -e devreye girmiyordu, yani cd
# başarısız olduğunda betik SRC='' ile devam edip kaynağı /bin/rgb sanıyordu —
# yani yanlış dosyayı kurardı. Ayrıştırılmış hâlde cd'nin hatası görülüyor.
SRC=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd) \
	|| { echo "Kaynak dizin çözülemedi" >&2; exit 1; }
readonly SRC
readonly LED=/sys/class/leds/rgb:kbd_backlight

(( EUID == 0 )) || { echo "Root gerekli:  sudo $0" >&2; exit 1; }

# Debian/Ubuntu'da düz 'su' ile root olunca PATH'te /sbin ve /usr/sbin yok; modprobe,
# udevadm gibi zorunlu komutlar orada duruyor ve "eksik" diye raporlanırdı.
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

say() { printf '  %s\n' "$*"; }

# Bağımlılıklar iki sınıf ve ayrım bilerek yapılıyor: eksikliği kurulumu
# anlamsız kılanlar (zorunlu) ile yokluğunda araç çalışmaya devam edenler
# (isteğe bağlı). Hepsini aynı kefeye koyup her eksikte durmak, arayüzü hiç
# istemeyip yalnızca CLI kullanan birini engellerdi.
#
# Biçim:  komut:paket[:eksikse ne olur]
# Paket adları Arch'ın adlarıdır ve yalnızca komutu tanıtmak içindir; kurulum satırı
# (arayüz bağımlılıkları) dağıtıma göre check_deps içinde /etc/os-release'ten seçilir.
readonly DEP_REQUIRED=(
	"install:coreutils"
	"getent:glibc"
	"grep:grep"
	"modprobe:kmod"
	"systemctl:systemd"
	"udevadm:systemd"
)
readonly DEP_OPTIONAL=(
	"gdbus:glib2:parlaklık UPower yerine doğrudan sysfs'e yazılır, GNOME kaydırıcısı gerçeklikten kopar"
	"runuser:util-linux:kurulum sonrası kendi kendine test atlanır"
	"update-desktop-database:desktop-file-utils:menü girdisi bir sonraki oturuma kadar görünmeyebilir"
)

# Yolu/komutları parametre almıyor ama dizileriyle birlikte tek parça çıkarılabilir
# olsun diye burada duruyor: tests/run.sh ensure_modules_load'da olduğu gibi
# fonksiyonu sed ile çıkarıp sahte bir PATH ile koşuyor.
check_deps() {
	local entry cmd pkg rest why missing=()

	for entry in "${DEP_REQUIRED[@]}"; do
		cmd=${entry%%:*}; pkg=${entry#*:}
		command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd  ($pkg)")
	done
	if (( ${#missing[@]} > 0 )); then
		echo "HATA: zorunlu komutlar eksik:" >&2
		printf '  - %s\n' "${missing[@]}" >&2
		echo "Kurulum hiçbir dosyaya dokunmadan durdu." >&2
		return 1
	fi
	say "zorunlu komutlar tamam (${#DEP_REQUIRED[@]} adet)"

	for entry in "${DEP_OPTIONAL[@]}"; do
		cmd=${entry%%:*}; rest=${entry#*:}; pkg=${rest%%:*}; why=${rest#*:}
		command -v "$cmd" >/dev/null 2>&1 \
			|| say "UYARI: '$cmd' yok ($pkg) — $why"
	done

	# Arayüz bağımlılıklarının paket adları dağıtımdan dağıtıma değişiyor; ID/ID_LIKE'a
	# bakıp o dağıtımın gerçek komutunu söylüyoruz. Tanınmayan dağıtımda uydurma bir
	# paket adı vermektense ne gerektiğini düz yazıyoruz.
	local gui_hint os_ids
	# shellcheck disable=SC1091  # sistem dosyası, depoda yok
	os_ids=$(. /etc/os-release 2>/dev/null; printf ' %s %s ' "${ID-}" "${ID_LIKE-}")
	case $os_ids in
		*" arch "*|*" cachyos "*|*" manjaro "*)
			gui_hint="sudo pacman -S python-gobject python-cairo gtk4 libadwaita" ;;
		*" debian "*|*" ubuntu "*)
			gui_hint="sudo apt install python3-gi python3-gi-cairo python3-cairo gir1.2-gtk-4.0 gir1.2-adw-1" ;;
		*" fedora "*|*" rhel "*)
			gui_hint="sudo dnf install python3-gobject python3-cairo gtk4 libadwaita" ;;
		*" suse "*|*" opensuse "*)
			gui_hint="sudo zypper install python3-gobject python3-gobject-cairo typelib-1_0-Gtk-4_0 typelib-1_0-Adw-1" ;;
		*)
			gui_hint="PyGObject, pycairo, GTK 4 ve libadwaita'yı dağıtımının paket yöneticisiyle kur" ;;
	esac

	# Arayüz PyGObject'e bağlı. Bu kontrol eskiden arayüz KURULDUKTAN sonra
	# yapılıyordu: eksikse kullanıcı "Kurulum tamam" mesajıyla açılmayan bir menü
	# girdisini birlikte alıyor ve sebebini kodda arıyordu. Yine durdurmuyoruz —
	# CLI tek başına çalışır ve asıl iş odur — ama en baştan söylüyoruz.
	if ! command -v python3 >/dev/null 2>&1; then
		say "UYARI: python3 yok — arayüz (rgb-gui) açılmaz, CLI çalışır"
	elif ! python3 -c 'import gi, cairo
gi.require_version("Gtk", "4.0"); gi.require_version("Adw", "1")
from gi.repository import Adw
raise SystemExit(Adw.get_minor_version() < 5)' 2>/dev/null; then
		say "UYARI: arayüzün bağımlılıkları eksik ya da libadwaita 1.5'ten eski — rgb-gui açılmaz, CLI çalışır"
		say "       kur:  $gui_hint"
	fi
	return 0
}

echo "==> Bağımlılıklar"
check_deps || exit 1

echo "==> Ön kontrol"
# Kuracağımız her dosyayı ÖNCE doğrula. Yarım kurulum en kötü durum: yeni CLI +
# eski udev kuralı gibi bir karışım, "kurulum başarılı" dedikten sonra çalışmayan
# bir sistem bırakır ve sebebi hiçbir yerde görünmez.
for f in bin/rgb gui/rgb-gui gui/dev.salih.RgbKbd.desktop README.md \
		udev/99-z-rgb-kbd-backlight.rules \
		systemd/rgb-restore.service systemd/rgb-resume.service; do
	[[ -f $SRC/$f ]] || { echo "HATA: kaynak dosya eksik: $f" >&2; exit 1; }
done

getent group video >/dev/null \
	|| { echo "HATA: 'video' grubu yok. udev kuralı bu gruba izin veriyor." >&2; exit 1; }

# Boru değil '< <(...)': 'grep -q' ilk eşleşmede çıkınca soldaki komut SIGPIPE alıyor
# ve pipefail bunu "bulunamadı" diye raporlayabiliyor (SC2337).
if ! grep -q '^clevo_wmi' < <(lsmod); then
	say "clevo_wmi yüklü değil, yükleniyor..."
	modprobe clevo_wmi || { echo "HATA: modprobe clevo_wmi başarısız. TUXEDO sürücüleri (tuxedo-drivers / tuxedo-drivers-dkms) ve çekirdek başlıkları kurulu mu? Bkz. README, 'Gereksinimler'." >&2; exit 1; }
fi

# LED, modprobe'dan hemen sonra belirmeyebilir; sysfs düğümü asenkron oluşuyor.
for _ in {1..20}; do
	[[ -e $LED/multi_intensity ]] && break
	sleep 0.25
done
[[ -e $LED/multi_intensity ]] || { echo "HATA: $LED yok. tuxedo_keyboard LED oluşturmamış." >&2; exit 1; }
say "LED hazır: $LED  (kanallar: $(<"$LED/multi_index"))"

# Dosyayı EZMEZ, satır ekler. Ad bize aitmiş gibi duruyor ama /etc/modules-load.d
# altındaki her dosya kullanıcınındır: içinde başka modüller varsa 'printf > dosya'
# onları sessizce siliyordu ve geri getirilemiyordu — uninstall.sh bu dosyaya
# bilerek hiç dokunmuyor (clevo_wmi RGB'nin varlık şartı, aracın değil), yani
# kaldırma da kaybı telafi etmiyordu. Kurulum idempotent olmak zorunda; üst üste
# çalıştırıldığında satırı çoğaltmaması da bu yüzden.
#
# Yolu parametre alıyor ki tests/run.sh fonksiyonu çıkarıp sahte dosyalarla
# koşabilsin — install.sh'ın kendisi root istediği için pakette çalıştırılamıyor.
ensure_modules_load() {
	local f=$1
	if [[ -e $f ]] && grep -qxE '[[:space:]]*clevo_wmi[[:space:]]*' "$f"; then
		say "$f zaten clevo_wmi içeriyor, dokunulmadı"
	elif [[ -e $f ]]; then
		printf 'clevo_wmi\n' >>"$f"
		say "$f içine clevo_wmi eklendi (var olan satırlar korundu)"
	else
		printf 'clevo_wmi\n' >"$f"
		say "$f oluşturuldu"
	fi
}

echo "==> clevo_wmi kalıcı yükleme"
ensure_modules_load /etc/modules-load.d/clevo_wmi.conf

echo "==> CLI"
install -Dm755 "$SRC/bin/rgb" /usr/local/bin/rgb
say "/usr/local/bin/rgb"

echo "==> Arayüz"
install -Dm755 "$SRC/gui/rgb-gui" /usr/local/bin/rgb-gui
# /usr/local/share altında: ikililer zaten /usr/local/bin'de, /usr/share'e koymak
# öneki (prefix) bölerdi ve orası dağıtımın paket yöneticisine ait — bu depodan
# gelen bir dosyanın gelecekte bir pacman paketiyle çakışıp ezilme riski var.
# /usr/local/share, XDG spesifikasyonunun varsayılan XDG_DATA_DIRS'inde (Arch'ta
# doğrulandı; oturumu bunu ezen bir dağıtımda menü girdisi görünmeyebilir — CLI ve
# 'rgb-gui' komutu yine çalışır).
install -Dm644 "$SRC/gui/dev.salih.RgbKbd.desktop" \
	/usr/local/share/applications/dev.salih.RgbKbd.desktop
# Menü girdisi anında görünsün; yoksa bir sonraki oturuma kadar bekliyor.
command -v update-desktop-database >/dev/null 2>&1 \
	&& update-desktop-database -q /usr/local/share/applications 2>/dev/null || true
say "/usr/local/bin/rgb-gui + uygulama menüsü girdisi"
# Arayüzün bağımlılık uyarısı buradaydı, artık en başta (check_deps): eksikliği
# kurulum bittikten sonra söylemek, kullanıcıya "Kurulum tamam" ile açılmayan bir
# menü girdisini aynı anda vermek demekti.

echo "==> Durum dizini"
# 3775 = setgid + sticky. setgid: içeride oluşan dosyalar 'video' grubunu miras
# alsın. sticky: grup yazılabilir bir dizinde herkes herkesin profilini silebilir,
# sticky bunu sahibiyle sınırlar.
install -d -o root -g video -m 3775 /var/lib/rgb /var/lib/rgb/profiles
# Daha önce 'sudo rgb ...' çalıştırılmışsa kayıtlı renk/profiller root:root 0644
# kalmış olabilir; o durumda kullanıcı bir daha renk kaydedemiyor ve gördüğü tek
# şey "renk kaydedilemedi" uyarısı oluyor. Kurulum bunu onarıyor.
#
# Sahip root DEĞİL, hedef kullanıcı olmalı. Sticky bit'te dosyayı yalnızca sahibi
# silebilir: 'chown root:video' yapan bir önceki sürüm, kullanıcının kendi
# kaydettiği profilleri bile silinemez hale getiriyordu ('rgb delete' -> EPERM) ve
# 'sudo ./install.sh' her çalıştığında hepsini yeniden bu duruma sokuyordu.
# SUDO_USER yoksa (doğrudan root kabuğu) sahipliğe hiç dokunmuyoruz — kimin adına
# hareket edeceğimizi bilmiyoruz, yanlış tahmin dosyayı erişilemez yapar.
if [[ -n ${SUDO_USER:-} ]]; then
	for f in /var/lib/rgb/color /var/lib/rgb/profiles/*; do
		[[ -f $f && ! -L $f ]] || continue
		# '|| true': tek bir onarılamayan dosya (ör. immutable) tüm kurulumu
		# udev/systemd adımlarına varmadan düşürmesin.
		chown "$SUDO_USER:video" "$f" 2>/dev/null || true
		chmod 0664 "$f" 2>/dev/null || true
	done
fi
say "/var/lib/rgb  (grup: video, setgid+sticky)"

echo "==> systemd üniteleri"
install -Dm644 "$SRC/systemd/rgb-restore.service" /etc/systemd/system/rgb-restore.service
install -Dm644 "$SRC/systemd/rgb-resume.service"  /etc/systemd/system/rgb-resume.service
install -Dm644 "$SRC/README.md" /usr/local/share/doc/rgb/README.md
# Korumasızdı: chroot/konteyner gibi systemd'nin çalışmadığı bir ortamda
# 'systemctl daemon-reload' 'set -e' ile betiği burada öldürüyordu — geriye CLI +
# arayüz + ünite DOSYALARI kurulmuş ama udev kuralı (aşağıda, üniteden SONRA
# kuruluyor) hiç kurulmamış bir sistem kalıyordu: ne root'suz erişim ne boot
# tetikleyici. Aşağıdaki udev adımları zaten aynı 'best effort' ilkesiyle yazılı;
# bu ikisi de aynı ilkeye uymalı.
if systemctl daemon-reload \
		&& systemctl enable rgb-restore.service rgb-resume.service >/dev/null; then
	say "rgb-restore.service ve rgb-resume.service etkin"
else
	say "UYARI: systemd ünitesi etkinleştirilemedi (chroot/konteyner olabilir)."
	say "       udev kuralı yine de kurulacak. Elle etkinleştirmek için:"
	say "       systemctl enable --now rgb-restore.service rgb-resume.service"
fi

echo "==> udev kuralı"
# systemd ünitelerinden SONRA kuruluyor, bilerek: kural ENV{SYSTEMD_WANTS} ile
# rgb-restore.service'i istiyor. Ters sırada 'udevadm' bir hata verirse (chroot,
# konteyner, pacman hook) script 'set -e' ile ölüyor ve geriye kural kurulmuş ama
# ünite kurulmamış bir sistem kalıyordu: her boot'ta "unit not found".
#
# Eski adı temizle: '99-z-' öneki tuxedo kuralından sonra çalışmak için geldi
# (gerekçe kural dosyasının içinde). İki kopya kalırsa chgrp iki kez çalışır ve
# hangisinin geçerli olduğu belirsizleşir.
rm -f /etc/udev/rules.d/99-rgb-kbd-backlight.rules
install -Dm644 "$SRC/udev/99-z-rgb-kbd-backlight.rules" \
	/etc/udev/rules.d/99-z-rgb-kbd-backlight.rules
# Bu üçü de 'best effort': kural dosyası diske yazıldı, en kötü ihtimalle bir
# sonraki boot'ta devreye girer. Yarım kurulum bırakmaktansa uyarıp devam et.
udevadm control --reload || say "UYARI: 'udevadm control --reload' başarısız — kural bir sonraki boot'ta etkin olacak"
udevadm trigger --subsystem-match=leds --action=change || say "UYARI: 'udevadm trigger' başarısız"
# 'settle' bir bekleme, bir güvence değil: kural henüz uygulanmamışsa aşağıdaki
# stat yanlış izinleri gösterir ama kurulum yine de tamamlanmalı.
udevadm settle || true
say "izinler: $(stat -Lc '%U:%G %a' "$LED/multi_intensity") multi_intensity"
say "izinler: $(stat -Lc '%U:%G %a' "$LED/brightness") brightness"

echo "==> Kurulum sonrası kendi kendine test"
# Kurulumun gerçekten çalıştığını iddia etmeden önce doğrula: yazma iznini
# root olarak değil, hedef kullanıcı olarak dene.
target_user=${SUDO_USER:-}
if [[ -n $target_user ]] && runuser -u "$target_user" -- \
		env RGB_STATE_DIR=/var/lib/rgb /usr/local/bin/rgb status >/dev/null 2>&1; then
	say "'$target_user' olarak 'rgb status' çalıştı"
	if runuser -u "$target_user" -- test -w "$LED/multi_intensity"; then
		say "'$target_user' multi_intensity'ye yazabiliyor — sudo gerekmeyecek"
	else
		say "UYARI: '$target_user' henüz yazamıyor. 'video' grubu üyeliği için yeniden giriş gerekebilir."
	fi
else
	say "UYARI: kendi kendine test atlandı/başarısız — kurulumdan sonra 'rgb status' ile dene"
fi

echo
echo "Kurulum tamam. Deneme:"
echo "  rgb status"
echo "  rgb orange"
echo "  rgb brightness 60"
# ${USER-root}: 'set -u' altında USER tanımsızsa script burada ölüyordu. Boş bir
# ortamdan gelen root kabuklarında (su -c, cron) USER gerçekten yok.
if ! grep -qw video < <(id -nG "${SUDO_USER:-${USER-root}}"); then
	echo
	echo "UYARI: '${SUDO_USER:-${USER-root}}' kullanıcısı 'video' grubunda değil. Ekle ve yeniden giriş yap:"
	echo "  sudo usermod -aG video ${SUDO_USER:-${USER-root}}"
fi
