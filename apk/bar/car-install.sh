#!/system/bin/sh
KIT="$(cd "$(dirname "$0")" && pwd)"
PKG=com.flyme.auto.systemuiplugin
DIR=/system/priv-app/AutoSystemUIPlugin
APK=$DIR/AutoSystemUIPlugin.apk
BAK=/data/local/gt-backup
LOWER=/mnt/gt-lower
MODE="$1"; shift
FORCE=0; CLEAN=0
for a in "$@"; do
    case "$a" in
        --force) FORCE=1 ;;
        --clean) CLEAN=1 ;;
    esac
done

die() { echo "ОШИБКА: $*"; exit 1; }

# B-291: 260551 отклоняет APK панели после перезагрузки даже при app_verify=false.
if [ "$MODE" = install ] && [ "$(getprop ro.product.device)" = antora1000_p145_eu ] &&
    [ "$(getprop ro.build.version.incremental)" = 260551 ]; then
    echo "ОШИБКА: Parrot на прошивке 260551 отклоняет плагин нижней панели при загрузке"
    exit 2
fi

# Второй установщик рядом с первым портит его копию заводского плагина и
# монтирование нижнего слоя — до ловушки уборки (она снесла бы чужой kit).
LOCK=/data/local/tmp/gt-bar.lock
# Замок брошенного запуска (13.10): sh машины не выполняет ловушку EXIT,
# если его убили (kill -9, у сайта обрыв USB или предел ожидания), — замок
# оставался навсегда, и каждый следующий запуск отвечал «установка уже
# идёт». Живого установщика нет — замок брошен, снимаем. Себя не считаем:
# свой процесс, родителя (sh -c с нашей командой) и свои подоболочки.
others() {
    for d in /proc/[0-9]*; do
        p=${d#/proc/}
        case "$p" in "$$"|"$PPID") continue ;; esac
        grep -q 'car-install[.]sh' $d/cmdline 2>/dev/null || continue
        [ "$(sed -n 's/^PPid:[[:space:]]*//p' $d/status 2>/dev/null)" = "$$" ] && continue
        echo $p
    done
}
if ! mkdir $LOCK 2>/dev/null; then
    [ -n "$(others)" ] && { echo "ОШИБКА: установка уже идёт"; exit 6; }
    rm -rf $LOCK
    mkdir $LOCK 2>/dev/null || { echo "ОШИБКА: установка уже идёт"; exit 6; }
fi

cleanup() {
    rc=$?
    rmdir $LOCK 2>/dev/null
    [ "$rc" = 3 ] && return
    case "$KIT" in
        /data/local/tmp/gt-bar) cd / && rm -rf "$KIT" ;;
    esac
}
trap cleanup EXIT
# Обрыв связи (HUP) установку не прерывает — она доходит до конца сама,
# с проверкой и откатом; TERM и Ctrl-C выходят через уборку.
trap '' HUP
trap 'exit 143' TERM INT

parked() {
    cmd car_service get-property-value 11400400 0 2>/dev/null | grep -q 'int32Values: \[4\]'
}

upper() {
    mount | grep ' on /system type overlay' | sed -n 's/.*upperdir=\([^,)]*\).*/\1/p' | head -1
}

is_ours() {
    unzip -l "$1" 2>/dev/null | grep -q 'assets/geelytune-build.txt' || unzip -p "$1" classes.dex 2>/dev/null | grep -q 'dev/mertsalov/geelytune'
}

# Файл с сервера беты: GeelyTune кладёт его в $KIT/server вместе с суммой
# (<файл>.sha256). Годится, только если сумма сошлась.
server_ok() {
    f="$KIT/server/$1"
    [ -s "$f" ] && [ -s "$f.sha256" ] && [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$(cat "$f.sha256")" ]
}

stock_to() {
    if [ -n "$(upper)" ]; then
        mkdir -p $LOWER
        mount --bind / $LOWER || die "не удалось открыть заводской слой /system"
        cp $LOWER$APK "$1"; rc=$?
        umount $LOWER; rmdir $LOWER
        [ $rc = 0 ] || die "в заводском слое нет плагина"
    else
        ver=$(dumpsys package $PKG 2>/dev/null | grep versionName | head -1 | cut -d= -f2)
        copy="$BAK/AutoSystemUIPlugin.stock-$ver.apk"
        # Система плагин не знает (отбросила при загрузке) — версии нет;
        # тогда единственная заводская копия, какая есть (13.10, QPU2).
        if [ -z "$ver" ]; then
            set -- "$1" $BAK/AutoSystemUIPlugin.stock-*.apk
            [ $# = 2 ] && [ -s "$2" ] && copy="$2"
            set -- "$1"
        fi
        if [ ! -s "$copy" ]; then
            touch $DIR/.gt-w 2>/dev/null || die "/system закрыт на запись: после первого adb remount перезагрузите машину и запустите установку снова"
            rm -f $DIR/.gt-w
            mkdir -p $BAK
            if is_ours $APK; then
                # 2.2.0: копия в /data — единственная, сброс её стирает;
                # тогда — с сервера беты (GeelyTune кладёт её в $KIT/server).
                srv="$KIT/server/AutoSystemUIPlugin.apk"
                server_ok AutoSystemUIPlugin.apk && ! is_ours "$srv" \
                    || die "на машине стоит наша сборка плагина, а копии заводского $ver в $BAK нет"
                [ -n "$ver" ] || copy="$BAK/AutoSystemUIPlugin.stock-server.apk"
                cp "$srv" "$copy.tmp" && mv "$copy.tmp" "$copy" || die "не удалось сохранить заводской плагин в $BAK"
                echo "   заводской плагин $ver загружен с сервера беты и сохранён: $copy"
            else
                cp $APK "$copy.tmp" && mv "$copy.tmp" "$copy" || die "не удалось сохранить заводской плагин в $BAK"
                echo "   заводской плагин $ver сохранён: $copy"
            fi
        fi
        cp "$copy" "$1"
    fi
}

place() {
    cp "$1" "$APK.gtnew" || { rm -f "$APK.gtnew"; die "не удалось записать $APK (adb remount прошёл?)"; }
    chown root:root "$APK.gtnew"
    chmod 644 "$APK.gtnew"
    mv -f "$APK.gtnew" $APK || { rm -f "$APK.gtnew"; die "не удалось записать $APK (adb remount прошёл?)"; }
    restorecon $APK 2>/dev/null || chcon u:object_r:system_file:s0 $APK
    rm -f $DIR/oat/arm64/*.odex $DIR/oat/arm64/*.vdex
    cmd package compile -f -m speed $PKG >/dev/null 2>&1 || echo "   перекомпиляция не прошла — плагин может не пережить перезагрузку"
}

restart_ui() {
    OLD_UI=$(pidof com.android.systemui)
    T0=$(date +%s)
    logcat -c
    logcat -b crash -c
    kill $OLD_UI 2>/dev/null
    i=0
    while [ $i -lt 30 ]; do
        sleep 1
        i=$((i + 1))
        now=$(pidof com.android.systemui)
        [ $i -ge 3 ] && [ -n "$now" ] && [ "$now" != "$OLD_UI" ] && return 0
    done
    WHY="SystemUI не перезапустился за 30 с"
    return 1
}

crashed() {
    logcat -d -b crash | grep 'com.android.systemui' | { [ -n "$OLD_UI" ] && grep -vw "$OLD_UI" || cat; } | grep -q .
}

# Плагин поднялся: строка в журнале или отметка старта в Settings.Global
# (BarCore.start пишет время первым делом). Журнал не опора (B-95, 17.10,
# EX5 EV 3042): logd выкидывает старые строки самого болтливого процесса,
# и строка SystemUI при запуске исчезает раньше, чем мы её прочтём.
started() {
    logcat -d -s GTBarCore:V | grep -q 'core started' && return 0
    st=$(settings get global geelytune_bar_started 2>/dev/null)
    case "$st" in ''|null|*[!0-9]*) return 1 ;; esac
    # Миллисекунды не влезают в 32-битные целые mksh — сравниваем секунды.
    [ "${st%???}" -ge "${T0:-0}" ]
}

ours_up() {
    i=0
    while [ $i -lt 60 ]; do
        crashed && { WHY="SystemUI упал с нашим плагином через $i с"; return 1; }
        started && break
        sleep 1
        i=$((i + 1))
    done
    [ $i -lt 60 ] || { WHY="плагин не отметился за 60 с (нет «core started»)"; return 1; }
    sleep 5
    [ -n "$(pidof com.android.systemui)" ] || { WHY="SystemUI пропал через 5 с после старта плагина"; return 1; }
    crashed && { WHY="SystemUI упал через 5 с после старта плагина"; return 1; }
    return 0
}

# Панель не поднялась (B-95, 17.10: отчёт сайта без падений — причины не
# видно): до отката, пока журнал не стёрт, — строки SystemUI с перезапуска
# и загрузчика плагинов в $FAIL; сайт кладёт его в отчёт. Вне $KIT: папку
# комплекта cleanup стирает на выходе.
FAIL=/data/local/tmp/gt-bar-fail.log
save_fail() {
    p=$(pidof com.android.systemui)
    all=$FAIL.all
    logcat -d -b main,system,crash -v threadtime > $all 2>/dev/null
    {
        echo "== причина: $WHY"
        echo "== комплект: $(cat "$KIT/version.txt" 2>/dev/null), SystemUI сейчас: ${p:-нет}, до перезапуска: ${OLD_UI:-нет}"
        echo "== отметка старта плагина: $(settings get global geelytune_bar_started 2>/dev/null), перезапуск: ${T0:-?}000"
        echo "== буфер журнала: $(logcat -g 2>/dev/null | tr '\n' ' ')"
        echo "== строк: $(grep -c '' $all), первая: $(grep -m1 -E '^[0-9]' $all | cut -c1-18)"
        echo "== наши теги и ошибки классов"
        grep -E "GTBar|AndroidRuntime|VerifyError|ClassNotFound|NoSuchMethod|NoSuchField|NoClassDef|LinkageError|ANR in" $all | tail -n 200
        echo "== загрузчик плагинов"
        grep -E "PluginInstanceManager|PluginManager|PluginInstance|FlymeAutoPlugin" $all | tail -n 150
        if [ -n "$p" ]; then
            echo "== журнал SystemUI ($p) с перезапуска"
            grep -E "^[0-9-]+ [0-9:.]+ +($(echo $p | tr ' ' '|')) +" $all | tail -n 400
        fi
    } > $FAIL 2>/dev/null
    rm -f $all
}

# Мест под ярлыки в заводской панели (15.10): у электрической (e245) — четыре,
# у EM-i — три, четвёртое место у неё занимает лючок бака. Лишний ярлык кладёт
# SystemUI в цикл падений — так у тех, кто ставил чужую сборку на четыре
# ярлыка, наша панель не поднималась и откатывалась.
case "$(getprop ro.product.name)$(getprop ro.build.product)" in
    *e245*) SLOTS=4 ;;
    *) SLOTS=3 ;;
esac

trim_shortcuts() {
    s=$(settings get secure sysui_plugin_shortcut_settings)
    [ -n "$s" ] && [ "$s" != null ] || return 0
    n=$(echo "$s" | tr ',' '\n' | grep -c .)
    [ "$n" -le $SLOTS ] && return 0
    mkdir -p $BAK
    echo "$s" > "$BAK/shortcuts-$(date +%Y%m%d-%H%M%S).txt"
    settings put secure sysui_plugin_shortcut_settings "$(echo "$s" | cut -d, -f1-$SLOTS)"
    echo "   ярлыков было $n, заводская панель держит $SLOTS — лишние сняты, список сохранён в $BAK"
}

# Проверка Parrot пропускает наш ключ (26.10, отчёт ETR-5AE, 254430
# e245_plus): свойство не false, а наш плагин, поставленный до отказа по
# Parrot, живёт через перезагрузки. Ключ у всех комплектов один — значит,
# новый тоже пройдёт. Доказательство — система знает плагин, файл наш и
# старше текущей загрузки: подписи сверяются на загрузке, а файл, подменённый
# после неё без перезагрузки, ещё не проверен (ловушка B-69).
parrot_passed() {
    pm path $PKG 2>/dev/null | grep -qx "package:$APK" || return 1
    unzip -l $APK 2>/dev/null | grep -q 'assets/geelytune-build.txt' \
        || unzip -p $APK classes.dex 2>/dev/null | grep -q 'dev/mertsalov/geelytune' || return 1
    boot=$(sed -n 's/^btime //p' /proc/stat)
    born=$(stat -c %Y $APK 2>/dev/null)
    [ -n "$boot" ] && [ -n "$born" ] && [ "$born" -lt "$boot" ]
}

kind() {
    if [ "$(md5sum $APK | cut -d' ' -f1)" = "$(md5sum "$1" | cut -d' ' -f1)" ]; then echo stock
    elif unzip -l $APK 2>/dev/null | grep -q 'assets/geelytune-build.txt'; then echo ours
    elif unzip -p $APK classes.dex 2>/dev/null | grep -q 'dev/mertsalov/geelytune'; then echo ours
    else echo other
    fi
}

revert() {
    trim_shortcuts
    place "$KIT/stock.apk"
    restart_ui || die "SystemUI не поднялся после возврата — перезагрузите машину"
    echo "   заводской плагин возвращён"
}

[ "$(id -u)" = 0 ] || die "нужен root: adb root"
parked || die "переведите машину в режим парковки (P)"

rm -f "$KIT/stock.apk" "$KIT/out.apk"
stock_to "$KIT/stock.apk"
VER=$(dumpsys package $PKG 2>/dev/null | grep versionName | head -1 | cut -d= -f2)
echo "   прошивка плагина: $VER"
echo "   комплект: $(cat "$KIT/version.txt" 2>/dev/null)"

case "$MODE" in
install)
    # Проверка подписи Parrot (13.10, плагин QPU2): при загрузке система
    # сверяет подпись приложений в /system с хранилищем Parrot, нашего ключа
    # там нет — плагин отбрасывается целиком и панелей нет, хотя без
    # перезагрузки всё работает. На ранних прошивках свойство пустое, а
    # проверка включена, поэтому выключенной считаем только явное false.
    # Или если система уже приняла наш ключ (parrot_passed).
    VERIFY=$(getprop ro.vendor.ecarx.app_verify)
    # Подпись GeelyTune в хранилище Parrot кладёт кнопка сайта «Разрешить
    # GeelyTune» — только там, где проверку не выключить, даже при
    # app_verify=false (260551 EM-i, 11.11, B-223: плагин поставился и
    # отброшен при загрузке). Ключ плагина публичный, в хранилище его нет.
    if [ -f /system/etc/security/parrot/geelytune.x509.pem ] && ! parrot_passed; then
        echo "   на этой прошивке проверку подписи Parrot не выключить — после перезагрузки система не пропустит плагин"
        echo "   на машине ничего не изменено"
        exit 2
    fi
    if [ -d /system/etc/security/parrot ] && [ "$VERIFY" != false ] && parrot_passed; then
        echo "   проверка подписи Parrot (app_verify='$VERIFY') уже пропустила наш плагин при загрузке — ставлю"
    elif [ -d /system/etc/security/parrot ] && [ "$VERIFY" != false ]; then
        echo "ОШИБКА: включена проверка подписи Parrot — после перезагрузки система не пропустит плагин"
        echo "   сначала снимите блокировку установки (комплект GeelyTune-unlock), затем повторите"
        echo "   на машине ничего не изменено"
        exit 7
    fi
    now=$(kind "$KIT/stock.apk")
    if [ "$now" = other ] && [ $FORCE = 0 ]; then
        echo "   на машине чужая сборка плагина (не заводская и не наша) — её правки пропадут"
        exit 3
    fi
    rm -f $FAIL
    PREV=""
    if [ "$now" != stock ]; then
        mkdir -p $BAK
        PREV="$BAK/AutoSystemUIPlugin.before-$(date +%Y%m%d-%H%M%S).apk"
        cp $APK "$PREV" || PREV=""
    fi
    echo "   сборка плагина на машине (около минуты)..."
    sh "$KIT/run.sh" "$KIT/stock.apk" "$KIT/out.apk" "$(cat "$KIT/version.txt")" >/dev/null 2>"$KIT/build.log"
    rc=$?
    if [ $rc = 2 ]; then
        echo "   плагин этой прошивки не поддерживается: $(grep ОТКАЗ "$KIT/build.log")"
        echo "   на машине ничего не изменено"
        exit 2
    fi
    [ $rc = 0 ] || die "сборка не удалась: $(tail -1 "$KIT/build.log")"
    # Ярлыков больше, чем мест, — до установки, а не только при откате.
    trim_shortcuts
    place "$KIT/out.apk"
    echo "   перезапуск панели..."
    if restart_ui && ours_up; then
        echo "   готово: сборка $(cat "$KIT/version.txt"), прошивка $VER"
        exit 0
    fi
    save_fail
    echo "   причина: $WHY"
    if [ "$now" = ours ] && [ -n "$PREV" ]; then
        echo "   панель не поднялась с новой сборкой — возвращаю прежнюю"
        place "$PREV"
        if restart_ui && ours_up; then
            echo "   прежняя сборка возвращена"
            exit 5
        fi
        echo "   прежняя сборка тоже не поднялась — возвращаю заводской"
    else
        echo "   панель не поднялась с нашим плагином — возвращаю заводской"
    fi
    revert
    exit 4
    ;;
remove)
    if [ $CLEAN = 1 ] && [ -n "$(upper)" ]; then
        trim_shortcuts
        rm -rf "$(upper)/priv-app/AutoSystemUIPlugin"
        sync
        echo "   плагин убран из /system целиком, машина перезагружается"
        reboot
        exit 0
    fi
    revert
    ;;
*)
    die "режим: install или remove"
    ;;
esac
