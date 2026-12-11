#!/usr/bin/env bash
cd "$(dirname "$0")/.."
source ./script/setup.sh

./build-docs.sh --release

rm -rf .tmp-published-site
mkdir .tmp-published-site && cd .tmp-published-site

git init
git fetch .. generated-html
git fetch https://github.com/nikitabobko/AeroSpace.git generated-html
git checkout FETCH_HEAD
rm -rf -- ./*
cp -r ../.site/* .

git add --all
git commit -m 'EMPTY MESSAGE'
git push git@github.com:nikitabobko/AeroSpace.git HEAD:generated-html
