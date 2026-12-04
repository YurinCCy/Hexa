# Hexa 绘图对照

这个独立页面把出厂画布 OpenChemLib 和 Kekule.js Composer 放在同一个手机尺寸下。两套画布各自保留编辑结果。「载入两边」会把输入的结构重置到两套画布。输入框留空时可从空白画起。

从项目根目录执行以下命令。对照页面及第三方许可生成在 `.toolchain/kekule-comparison/site`。在浏览器打开目录里的 `index.html` 即可离线使用。

```powershell
New-Item -ItemType Directory -Force .toolchain/kekule-comparison
npm pack kekule@1.0.4 --ignore-scripts --pack-destination .toolchain/kekule-comparison
tar -xf .toolchain/kekule-comparison/kekule-1.0.4.tgz -C .toolchain/kekule-comparison
node tools/chemistry/kekule-prototype/prepare.mjs
node tools/chemistry/kekule-prototype/check.mjs
```

两边都由 OpenChemLib 核验并导出异构 SMILES。Composer 通过 V3000 交换结构。格式测试覆盖两种楔键构型、指定和未指定的 E/Z、未指定手性、同位素、离子和盐。
`prepare.mjs` 的输出目录独立于 Flutter 的应用资产。
