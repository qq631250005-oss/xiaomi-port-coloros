#!/bin/bash
set -e
cd work
LOG_DIR="packlog"
mkdir -p "$LOG_DIR"
EXEC_LOG="$LOG_DIR/run.log"
exec > >(tee -a "$EXEC_LOG") 2>&1
note() { echo "::notice title=$1::$2"; }
err()  { echo "::error title=$1::$2"; }
dump_logs() {
  local rc=$?
  trap - ERR
  set +e
  err "fail" "退出码 $rc | ${BASH_COMMAND:0:250}"
  local i=0
  while IFS= read -r line; do
    i=$((i + 1))
    [ -z "$line" ] && continue
    err "L$i" "${line:0:800}"
  done <<< "$(tail -4 "$EXEC_LOG" 2> /dev/null)"
  exit "$rc"
}
trap 'dump_logs' ERR

# 只处理逻辑分区（动态分区），不要携带 abl/xbl/modem 等固件分区
ALLOW="system system_ext product vendor odm vendor_dlkm odm_dlkm system_dlkm mi_ext my_product my_bigball my_heytap my_carrier my_stock my_region my_preload my_manifest"
SKIP_PARTS="${SKIP_PARTS:-my_stock}"
# ★ 只有这里列出的分区会从目录重新打包，其余一律用供体/底包的原始镜像（保 xattr 风险最小）
REPACK_PARTS="${REPACK_PARTS:-vendor odm}"
OUT=output
mkdir -p "$OUT"
DEVICE="${CFG_DEVICE_MODEL:-${DEVICE_MODEL:-zizhan}}"
SYSTEM_NAME="${CFG_DEVICE_SYSTEM_NAME:-${SYSTEM_NAME:-ColorOS}}"
IMG_BASE="${DEVICE}-${SYSTEM_NAME}-A${ANDROID_VER:-15}-$(date +%y%m%d)"
to_mb() { echo $(( ($(stat -c %s "$1" 2> /dev/null || echo 0) + 1048575) / 1048576 )); }
note "env" "allow=[$ALLOW] skip=[$SKIP_PARTS] repack=[$REPACK_PARTS]"

# mkfs.erofs 以 root 跑才能把 security.selinux / security.capability 写进镜像
SUDO=""
if sudo -n true 2> /dev/null; then SUDO="sudo -E"; fi

# ---------- 准备可用的 mkfs.erofs ----------
MKFS=""
probe_erofs() {
  local bin=$1
  [ -x "$bin" ] || command -v "$bin" > /dev/null 2>&1 || return 1
  T=$(mktemp -d); mkdir -p "$T/x"; echo t > "$T/x/f"
  if $SUDO "$bin" "$T/t1.img" "$T/x" > "$T/l1" 2>&1; then MKFS=$bin; rm -rf "$T"; return 0; fi
  rm -rf "$T"
  return 1
}
if probe_erofs mkfs.erofs; then
  note "erofs" "系统自带可用：$MKFS"
else
  note "erofs" "系统自带不可用，源码编译 1.8"
  if [ ! -x erofs-utils/mkfs/mkfs.erofs ]; then
    sudo apt-get install -y git autoconf automake libtool pkg-config liblz4-dev libselinux1-dev uuid-dev zlib1g-dev > "$LOG_DIR/erofs-deps.log" 2>&1 || true
    if [ ! -d erofs-utils ]; then
      git clone --depth 1 https://git.kernel.org/pub/scm/linux/kernel/git/xiang/erofs-utils.git erofs-utils > "$LOG_DIR/erofs-clone.log" 2>&1 || git clone --depth 1 https://github.com/erofs/erofs-utils.git erofs-utils >> "$LOG_DIR/erofs-clone.log" 2>&1
    fi
    cd erofs-utils
    ./autogen.sh > ../$LOG_DIR/erofs-build.log 2>&1 || true
    ./configure --enable-lz4 >> ../$LOG_DIR/erofs-build.log 2>&1 || true
    make -j"$(nproc)" >> ../$LOG_DIR/erofs-build.log 2>&1 || true
    cd ..
  fi
  if probe_erofs "$PWD/erofs-utils/mkfs/mkfs.erofs"; then
    note "erofs" "编译成功：$MKFS"
  else
    err "erofs-build" "$(tail -4 "$LOG_DIR/erofs-build.log" 2> /dev/null | tr '\n' ' ' | cut -c1-800)"
    exit 1
  fi
fi

REPACKED=""
KEPT=""
cd coloros
for dir in */; do
  name="${dir%/}"
  case " $ALLOW " in *" $name "*) ;; *) continue ;; esac
  case " $SKIP_PARTS " in *" $name "*) echo ">>> 跳过 $name"; continue ;; esac
  [ -d "$name" ] || continue

  case " $REPACK_PARTS " in
    *" $name "*) ;;
    *)
      if [ -f "$name.img" ]; then
        echo ">>> $name 保留原镜像（不在 repack 名单）"
        KEPT="$KEPT $name"
        continue
      fi
      ;;
  esac

  # 关键修正：只要决定要重打，就必须先把旧 img 删掉。
  # 原逻辑是“$name.img 已存在就 continue”，导致目录里的补丁（fstab、build.prop）全部白改。
  rm -f "$name.img"
  echo ">>> 打包 $name"
  if $SUDO "$MKFS" -zlz4 --mount-point="/$name" "$name.img" "$name" > "../$LOG_DIR/$name.log" 2>&1; then
    $SUDO chown "$(id -u):$(id -g)" "$name.img" 2> /dev/null || true
    echo "    erofs OK $(to_mb "$name.img")MB"
    REPACKED="$REPACKED $name"
  elif $SUDO "$MKFS" "$name.img" "$name" > "../$LOG_DIR/$name.log" 2>&1; then
    $SUDO chown "$(id -u):$(id -g)" "$name.img" 2> /dev/null || true
    echo "    erofs OK（无 lz4/mount-point）$(to_mb "$name.img")MB"
    REPACKED="$REPACKED $name"
  else
    err "pk-$name" "$(tail -3 "../$LOG_DIR/$name.log" | tr '\n' ' ' | cut -c1-700)"
    exit 1
  fi
done
cd ..
note "repacked" "重打包:[$REPACKED] 保留原镜像:[$KEPT]"

# ---------- 导出镜像到 output（单个分区刷入，不用 lpmake） ----------
cd coloros
for name in $ALLOW; do
  case " $SKIP_PARTS " in *" $name "*) continue ;; esac
  if [ ! -f "$name.img" ]; then echo ">>> 缺少 $name.img，跳过"; continue; fi
  SZ=$(stat -c %s "$name.img")
  DST="../$OUT/${IMG_BASE}-$name.img"
  cp "$name.img" "$DST"
  echo "    导出 $name: $((SZ/1024/1024)) MB"
done
cd ..

note "summary" "$(ls -lh "$OUT"/*.img 2> /dev/null | awk '{print $9":"$5}' | tr '\n' ' ' | cut -c1-900)"
note "done" "共 $(ls -1 "$OUT"/*.img 2> /dev/null | wc -l) 个镜像已就绪，路径 work/output"
