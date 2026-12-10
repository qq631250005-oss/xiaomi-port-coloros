#!/bin/bash
set -e
cd work

# runner 上没有 payload-dumper-go（apt 也不提供），exit 127 就死在这
ensure_tools() {
  if ! command -v payload-dumper-go > /dev/null 2>&1; then
    echo ">>> 安装 payload-dumper-go"
    curl -L --retry 3 -o /tmp/pdg.tar.gz \
      https://github.com/ssut/payload-dumper-go/releases/download/2.1.0/payload-dumper-go_2.1.0_linux_amd64.tar.gz
    sudo tar -xzf /tmp/pdg.tar.gz -C /usr/local/bin payload-dumper-go
    sudo chmod +x /usr/local/bin/payload-dumper-go
  fi
  if ! command -v lpunpack > /dev/null 2>&1; then
    sudo apt install -y android-sdk-libsparse-utils > /dev/null 2>&1 || true
    command -v lpunpack > /dev/null 2>&1 || echo ">>> 提示: lpunpack 不可用（payload 包不需要）"
  fi
  payload-dumper-go --version || true
}

# 需要改 fstab 的分区：解包后删掉原 img，让 pack.sh 用修改过的目录重新打包
REPACK_PARTS="${REPACK_PARTS:-vendor odm}"

unpack_rom() {
  local name=$1
  mkdir -p "$name" && cd "$name"
  unzip -o "../download/$name.zip" > /dev/null

  if [ -f payload.bin ]; then
    echo ">>> payload-dumper-go 解包 $name"
    payload-dumper-go -o . payload.bin
  fi

  if [ -f super.img ]; then
    simg2img super.img super.raw.img
    lpunpack super.raw.img .
    rm -f super.raw.img
  fi

  for img in *.img; do
    [ -f "$img" ] || continue
    base="${img%.img}"
    # 目录名必须是分区名（原脚本用 $img.dir，pack.sh 会拼出 vendor.img.dir.img 这种废镜像）
    rm -rf "$base"
    fsck.erofs --extract="$base" "$img" > /dev/null 2>&1 || echo ">>> $img 不是 erofs，保留原镜像"

    case " $REPACK_PARTS " in
      *" $base "*)
        if [ -d "$base" ]; then
          echo ">>> $base 将重新打包（需要改 fstab）"
          rm -f "$img"
        fi
        ;;
    esac
  done
  du -sh . 2> /dev/null || true
  cd ..
}

ensure_tools
unpack_rom base
unpack_rom coloros

echo ">>> base:"; ls -1 base/*.img 2> /dev/null | head -40 || true
echo ">>> coloros:"; ls -1 coloros/*.img 2> /dev/null | head -40 || true
echo ">>> 待重打包目录:"; ls -d coloros/vendor coloros/odm 2> /dev/null || true
