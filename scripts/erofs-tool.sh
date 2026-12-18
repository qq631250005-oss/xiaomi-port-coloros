#!/bin/bash
# 统一提供 erofs-utils 1.8（mkfs + fsck）。
# 为什么要自己编译：ubuntu-22.04 apt 里的 1.4 有两个致命问题——
#   1) mkfs.erofs 太老，--mount-point 不支持，打出来的镜像有些功能验证不过；
#   2) fsck.erofs --extract 不恢复 xattr，解包再重打会把 security.selinux /
#      security.capability 全丢掉，刷进机器后 vendor 里的服务全被 SELinux 挡。
set -e
mkdir -p work
cd work

note() { echo "::notice title=$1::$2"; }

if [ -x erofs-utils/mkfs/mkfs.erofs ] && [ -x erofs-utils/fsck/fsck.erofs ]; then
  note "erofs" "已有编译产物，直接链接"
else
  sudo apt-get install -y git autoconf automake libtool pkg-config liblz4-dev libselinux1-dev uuid-dev zlib1g-dev libfuse-dev > /dev/null 2>&1 || true
  if [ ! -d erofs-utils ]; then
    git clone --depth 1 https://github.com/erofs/erofs-utils.git erofs-utils > /dev/null 2>&1 || \
      git clone --depth 1 https://git.kernel.org/pub/scm/linux/kernel/git/xiang/erofs-utils.git erofs-utils > /dev/null 2>&1
  fi
  cd erofs-utils
  ./autogen.sh > /dev/null 2>&1 || true
  ./configure --enable-lz4 --enable-fuse > /dev/null 2>&1 || ./configure --enable-lz4 > /dev/null 2>&1 || true
  make -j"$(nproc)" > /dev/null 2>&1
  cd ..
fi

sudo ln -sf "$PWD/erofs-utils/mkfs/mkfs.erofs" /usr/local/bin/mkfs.erofs
sudo ln -sf "$PWD/erofs-utils/fsck/fsck.erofs" /usr/local/bin/fsck.erofs
command -v dump.erofs > /dev/null 2>&1 || sudo ln -sf "$PWD/erofs-utils/dump/dump.erofs" /usr/local/bin/dump.erofs 2> /dev/null || true

note "erofs" "mkfs=$(mkfs.erofs --version 2>&1 | head -1) | fsck=$(fsck.erofs --version 2>&1 | head -1)"
