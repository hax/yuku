# Parser recovery experiments

这些是未合入的实验、草稿和对照实现，不是发布版本或待合并分支。按工作目标查看 [逐项说明](STATUS.md)。

仅一个归档分支；分支顶层是索引，不是产品源码。点击下表提交即可浏览或检出完整源码。原 SHA 用于对照历史测量；公开 SHA 用于取回。为避免暴露本机信息，历史回放说明中的本地路径/运行者别名已替换；候选产品源码、测试和包文件没有改动。开发中的暂存/工作层单独保存，不视为已测试的候选。

```sh
git fetch https://github.com/hax/yuku.git refs/heads/archive/parser-recovery-20261231
# 将 SHA 替换为表中的公开提交 ID
git worktree add --detach ../recovery-review SHA
```

| 工作 / 变体 | 原提交标识 | 公开源码 |
| --- | --- | --- |
| `draft-error-boundary-owner-650-staged` | `719148837996c51132d1f2796ee546a2c1f75e0a` | [d146dc49bdcd77f0d1a661219e45e6afbebf80af](https://github.com/hax/yuku/tree/d146dc49bdcd77f0d1a661219e45e6afbebf80af) |
| `draft-error-boundary-owner-650-working` | `7f4fdb2a6ae3320978de8ac429b01f70611de167` | [181ff79890bb933393d6d7c36e1fb0a121e62a69](https://github.com/hax/yuku/tree/181ff79890bb933393d6d7c36e1fb0a121e62a69) |
| `draft-error-prefix-cold-events-650-working` | `e24ee090f6120d294f1a102e58d7ce28c53d707f` | [520e0375a349bf7fed5c46f2c7c33d2bd9859470](https://github.com/hax/yuku/tree/520e0375a349bf7fed5c46f2c7c33d2bd9859470) |
| `draft-error-prefix-singleton-decorators-650-working` | `a04a02eb04987dcf7482f1bc9c6af4ad440caa5e` | [7a991f9e2d030a3729c8d29e4e70da49162a6cb6](https://github.com/hax/yuku/tree/7a991f9e2d030a3729c8d29e4e70da49162a6cb6) |
| `draft-stage5-generator-invalid-route-working` | `4d371c2e769ff5c55affd1575b1928919bcd1b84` | [123103fafc93b5b71758104764e9e4ccd3b9aa0f](https://github.com/hax/yuku/tree/123103fafc93b5b71758104764e9e4ccd3b9aa0f) |
| `s04-at-036a0bf2` | `036a0bf20e9440131c77df99c8a800e53cfe5333` | [172ef4368362a6ffca69a42be9a8f4226921113f](https://github.com/hax/yuku/tree/172ef4368362a6ffca69a42be9a8f4226921113f) |
| `s04-at-b0332296` | `b033229629a624326b6cce46573fc0d6789b91b2` | [c22ebb0b4dc64c5983fecf11b6bfdc6f4365c22f](https://github.com/hax/yuku/tree/c22ebb0b4dc64c5983fecf11b6bfdc6f4365c22f) |
| `s04-at-d04d4e44` | `d04d4e44756a880613962e77fe6cbe8deef17aab` | [b85130ef50bf71c8bb155505ecae99d8ff792e0d](https://github.com/hax/yuku/tree/b85130ef50bf71c8bb155505ecae99d8ff792e0d) |
| `s04-at-e7aa951b` | `e7aa951b8830ba4d83b5c04a4eb4d53f59b3a982` | [1b20b5c02ada6562fa0987d1a657429c67e087b7](https://github.com/hax/yuku/tree/1b20b5c02ada6562fa0987d1a657429c67e087b7) |
| `s04-number-42f8324b` | `42f8324bcdcf6e72bc6b164c3b19948a397d93ab` | [7ef9b37e07b586e54b34634a66af9ae46702181c](https://github.com/hax/yuku/tree/7ef9b37e07b586e54b34634a66af9ae46702181c) |
| `s04-number-55c5e6f8` | `55c5e6f824dc2f9ada53f6a4e2a6c150705bce32` | [669ef77f1072bb072cd1619da61de6a18eefbd02](https://github.com/hax/yuku/tree/669ef77f1072bb072cd1619da61de6a18eefbd02) |
| `s04-number-67bd52c4` | `67bd52c41a08840c3e0af034616d3e2c2865b956` | [21eb78abb3583f2790361bff1e4cf1907adc8ae0](https://github.com/hax/yuku/tree/21eb78abb3583f2790361bff1e4cf1907adc8ae0) |
| `s04-number-80eefe51` | `80eefe5142ccd383ef830f816ffcd0e7176672b7` | [b8a743a02cd79e48154a3b11fd7c79164dc3dad3](https://github.com/hax/yuku/tree/b8a743a02cd79e48154a3b11fd7c79164dc3dad3) |
| `s04-number-9a0d3aae` | `9a0d3aae8acfff3f682cff9d41118ab65e044f06` | [5c6760892e16864d725b50cdae71773229b82ff1](https://github.com/hax/yuku/tree/5c6760892e16864d725b50cdae71773229b82ff1) |
| `s04-number-9ff4ea0a` | `9ff4ea0afd2a09f9e1e7d83db5c6f7cd692e26de` | [a508fbde8fccbf5a653f2cd6bf278ee10b503d17](https://github.com/hax/yuku/tree/a508fbde8fccbf5a653f2cd6bf278ee10b503d17) |
| `s04-number-a8a2c878` | `a8a2c8785e36967ad50d837711adce4d88c8844f` | [601770a0025b84f7a112af2a7d56e1eedbcfa279](https://github.com/hax/yuku/tree/601770a0025b84f7a112af2a7d56e1eedbcfa279) |
| `s04-number-bce3ad58` | `bce3ad589e71780af7de71969d3d7afe1baa296f` | [ccbb73ef19bc80523cea7dcad27e8637c6affd35](https://github.com/hax/yuku/tree/ccbb73ef19bc80523cea7dcad27e8637c6affd35) |
| `s05-b-keep-method-4fc60b66` | `4fc60b6633399a4d602b211bc88eb6daf51d967d` | [8ef3bedd809b462e0c19996baba00eadfcdb7e2a](https://github.com/hax/yuku/tree/8ef3bedd809b462e0c19996baba00eadfcdb7e2a) |
| `s05-b-keep-method-74147173` | `74147173cf95a5af17d442d5cdb9f6e0274f2a87` | [1e09478f34976a1b7476b994e3b77a590ea72a53](https://github.com/hax/yuku/tree/1e09478f34976a1b7476b994e3b77a590ea72a53) |
| `s05-b-keep-method-85ba4d41` | `85ba4d41197ff56f3b9c7bc96c312b87aea8ef73` | [274a172765d8365fbfe262ae58ed3dc4fac833bb](https://github.com/hax/yuku/tree/274a172765d8365fbfe262ae58ed3dc4fac833bb) |
| `s05-b-keep-method-889fb3bb` | `889fb3bb8ee9d363260d8d75e51f4416c0f37526` | [60b600d4c63848fb4ea49ebbf1b6c7f75b35c837](https://github.com/hax/yuku/tree/60b600d4c63848fb4ea49ebbf1b6c7f75b35c837) |
| `s05-b-keep-method-9192f5bc` | `9192f5bc783367120d1d26db9d61590454ba4822` | [3e35fcb13a0b506c933d1023fd91f334e141a1a2](https://github.com/hax/yuku/tree/3e35fcb13a0b506c933d1023fd91f334e141a1a2) |
| `s05-b-omit-method-36be3a9c` | `36be3a9c9a80b91af258e93eeab61f49a22cc497` | [cd7e2b8561661dc62a8192cacd10ac8111ad8d7a](https://github.com/hax/yuku/tree/cd7e2b8561661dc62a8192cacd10ac8111ad8d7a) |
| `s05-b-omit-method-5cede21d` | `5cede21dbb7e1d17e0ac0736ec9563a5ee63ef44` | [b8986d5db9ecb0b0129e47dd1b7b8da36343894d](https://github.com/hax/yuku/tree/b8986d5db9ecb0b0129e47dd1b7b8da36343894d) |
| `s05-b-omit-method-78d94bc8` | `78d94bc8294fa323ab1e6e282a67ef84b52b2666` | [6802052f67904993748ae1b0805ed93299a5176b](https://github.com/hax/yuku/tree/6802052f67904993748ae1b0805ed93299a5176b) |
| `s05-b-omit-method-fe134c12` | `fe134c128fb9ef4c240a7677c0e6bb31d526d6dd` | [d3a8cbc1c0fc3c38fb066e5a2aad41decd101c5d](https://github.com/hax/yuku/tree/d3a8cbc1c0fc3c38fb066e5a2aad41decd101c5d) |
| `s05-interface-superseded-31162f04` | `31162f045c4b1f6bbf8332f791b4840cc18f074c` | [63982b3650efbb5e7ccbff5c41bfaacbea14f009](https://github.com/hax/yuku/tree/63982b3650efbb5e7ccbff5c41bfaacbea14f009) |
| `s05-interface-superseded-b4d837c7` | `b4d837c7d789f4b52d4de93198a70188ee74286d` | [79f80a80d4e6556c72321b46dd29866ee2a8377f](https://github.com/hax/yuku/tree/79f80a80d4e6556c72321b46dd29866ee2a8377f) |
| `s05-interface-superseded-bae9b73e` | `bae9b73eb493805661c3970f405274c583968b4a` | [469c5b3aa90f2e3c1a611d557b750f65c34db3ac](https://github.com/hax/yuku/tree/469c5b3aa90f2e3c1a611d557b750f65c34db3ac) |
| `s05-interface-superseded-bc2ddc38` | `bc2ddc38a884f851f624f9b9ba317ecb0cf002d7` | [bd0b9354b2cfd5a761e4ac84c81882a65953141a](https://github.com/hax/yuku/tree/bd0b9354b2cfd5a761e4ac84c81882a65953141a) |
| `s05-interface-superseded-d012c3ab` | `d012c3ab3a18c19e513fa13876312980ad358928` | [d766df885ed78794281c2f8813537c3be15f2d83](https://github.com/hax/yuku/tree/d766df885ed78794281c2f8813537c3be15f2d83) |
| `s05-interface-superseded-e012d8d6` | `e012d8d60ee71f9c6589ae001956aae898602a7a` | [bd68f4fbd8444b65f87311005cebb6d204673083](https://github.com/hax/yuku/tree/bd68f4fbd8444b65f87311005cebb6d204673083) |
| `s05-mixed-heritage-0037464b` | `0037464b6180dfb3ddc3512291bf6a88adb544bf` | [15d2009c4fd219bd96f067f3c2f6bed4ca4fa4c6](https://github.com/hax/yuku/tree/15d2009c4fd219bd96f067f3c2f6bed4ca4fa4c6) |
| `s05-mixed-heritage-1e88e984` | `1e88e984e1f74cbb69ab01ae19a503d13462b2ec` | [269e05b2beb25502e4151fee99e10818eb4c1e04](https://github.com/hax/yuku/tree/269e05b2beb25502e4151fee99e10818eb4c1e04) |
| `s05-mixed-heritage-261154ef` | `261154ef30cf0bb1098c0ad06a051f2b17ba4638` | [f465899c7fc4bb969cb18f2b047dfbe292b166b3](https://github.com/hax/yuku/tree/f465899c7fc4bb969cb18f2b047dfbe292b166b3) |
| `s05-mixed-heritage-3f110fe0` | `3f110fe055c8a8f8145d2bd3a5653ab948cdc6a4` | [85ef6a4218b3183e4aa7b1f982f730baef561733](https://github.com/hax/yuku/tree/85ef6a4218b3183e4aa7b1f982f730baef561733) |
| `s05-mixed-heritage-6e14d599` | `6e14d599777b9999ab357cb53db8834087baaa27` | [556e4c47246f64b7d0dfaa971cb922694bdf6744](https://github.com/hax/yuku/tree/556e4c47246f64b7d0dfaa971cb922694bdf6744) |
| `s05-mixed-heritage-71e1fd2c` | `71e1fd2c176228acef55b9b2b5719d798190280c` | [94eccf6caf2941d26fe518e446ebc6bb2b8effcd](https://github.com/hax/yuku/tree/94eccf6caf2941d26fe518e446ebc6bb2b8effcd) |
| `s05-mixed-heritage-7f281169` | `7f281169bc6467e6d8673a8d8ffe295ab2022450` | [c7960129e1eddcb3da5f17e5a3f1d4b59f38a545](https://github.com/hax/yuku/tree/c7960129e1eddcb3da5f17e5a3f1d4b59f38a545) |
| `s05-mixed-heritage-7fca0a8d` | `7fca0a8de95739b7454a3a43443e159eb268cf9e` | [0a0388681b918a30a448625111bf59d7f3942133](https://github.com/hax/yuku/tree/0a0388681b918a30a448625111bf59d7f3942133) |
| `s05-mixed-heritage-d8f422df` | `d8f422df7ed4e09883c920737e4335872f65bf6b` | [91333024fcdcb70b2201db622649a446fd78e1b0](https://github.com/hax/yuku/tree/91333024fcdcb70b2201db622649a446fd78e1b0) |
| `s05-mixed-heritage-d9ae0d19` | `d9ae0d19d9562844098e1d5cbce1aa1da343ceab` | [9ac76d31432d3344f4c5897d7e78eaf9e8663809](https://github.com/hax/yuku/tree/9ac76d31432d3344f4c5897d7e78eaf9e8663809) |
| `s05-mixed-heritage-e05db776` | `e05db77696e9aea6def7dae2bf50bb8455474afa` | [5b4aa2490038ea6b306c712d47e483ce88ad48fc](https://github.com/hax/yuku/tree/5b4aa2490038ea6b306c712d47e483ce88ad48fc) |
| `s05-paren-54376a79` | `54376a79274b101df16b67a360df1390c0c0f05c` | [82917f0cc7cb0fb9a028cb353f83c37f29e0cdc7](https://github.com/hax/yuku/tree/82917f0cc7cb0fb9a028cb353f83c37f29e0cdc7) |
| `s05-paren-6e795181` | `6e7951817de66ae522ebf6e75d878ac843b79c04` | [59790ad0e45c3b8a33991a88f646b794e0480b22](https://github.com/hax/yuku/tree/59790ad0e45c3b8a33991a88f646b794e0480b22) |
| `s05-paren-adbb678c` | `adbb678c82ddc774d3107f07e35a5e17ae0174f5` | [737c8254f0f5c4edbeb3af5528e074704eec3045](https://github.com/hax/yuku/tree/737c8254f0f5c4edbeb3af5528e074704eec3045) |
| `s05-paren-b47c369b` | `b47c369b658c8872b1588001d6474eeac441ea7b` | [285da46a325a302bb3f91a076e075129820be579](https://github.com/hax/yuku/tree/285da46a325a302bb3f91a076e075129820be579) |
| `s05-super-8934735f` | `8934735fc922e1d00096417ec5abf967c9dbef3e` | [6c69a0a1f204e2d73487075c0748168da2130415](https://github.com/hax/yuku/tree/6c69a0a1f204e2d73487075c0748168da2130415) |
| `s05-super-b059896b` | `b059896bf537bdc1c8a9385a3720335a260dd77c` | [7542df1b238e2991dbe6172a1ba3e04807efce6f](https://github.com/hax/yuku/tree/7542df1b238e2991dbe6172a1ba3e04807efce6f) |
| `s05-super-be394892` | `be394892348b64d2fb6b50fbc4355d73c070be17` | [24c1fa8185aa17e62a861efbec4a109fb0f4352b](https://github.com/hax/yuku/tree/24c1fa8185aa17e62a861efbec4a109fb0f4352b) |
| `s05-super-cce3edf8` | `cce3edf8f9b96166adae93b405bc2d2f69ad13a9` | [53974fb6eec8c9e665bb5f9124e1b8eb6b65dca1](https://github.com/hax/yuku/tree/53974fb6eec8c9e665bb5f9124e1b8eb6b65dca1) |
| `s05-super-fd89e44b` | `fd89e44be87699470efc76c3317c05fbc5572917` | [be6cd0f99f50c938da9f69bcd8de3141cc9aed76](https://github.com/hax/yuku/tree/be6cd0f99f50c938da9f69bcd8de3141cc9aed76) |
| `s06-g1-0feef121` | `0feef1218929422107de1dbd7688926cc2444796` | [338eaec312859c5f414c5edff73049070de56082](https://github.com/hax/yuku/tree/338eaec312859c5f414c5edff73049070de56082) |
| `s06-g1-1883ad9a` | `1883ad9a871f595403aded9b1b959a70644fae24` | [edadb38fcde8053c3623eeeb687f3567d83c8ed7](https://github.com/hax/yuku/tree/edadb38fcde8053c3623eeeb687f3567d83c8ed7) |
| `s06-g1-211d09a6` | `211d09a6123ad034c44ff97ea87348cfb0283d92` | [c932b349c03a6b3e8e1a15cf388d61cbbdc4558e](https://github.com/hax/yuku/tree/c932b349c03a6b3e8e1a15cf388d61cbbdc4558e) |
| `s06-g1-3c378fde` | `3c378fde826d304221ad2c14df8d7bdf044b4a83` | [1c56cdcc3dc6cdcbbe1cde13c541ff751f0922c8](https://github.com/hax/yuku/tree/1c56cdcc3dc6cdcbbe1cde13c541ff751f0922c8) |
| `s06-g1-3f832840` | `3f832840b6f9dab8ac0565964e82762354944692` | [b8514441d67ead1b1d391e4e4220d815cd4ee232](https://github.com/hax/yuku/tree/b8514441d67ead1b1d391e4e4220d815cd4ee232) |
| `s06-g1-76f16145` | `76f161454197eac15eb673a530d2db9cee5ad1bd` | [957123fa501f82cfd7e3e9aed30a2a231af11b74](https://github.com/hax/yuku/tree/957123fa501f82cfd7e3e9aed30a2a231af11b74) |
| `s06-g1-8c30ddd5` | `8c30ddd579cf22f15e09470a10a9b3c8b2279f01` | [eacfc35d8f47d34d151194e3b12d7ceb79c19ef0](https://github.com/hax/yuku/tree/eacfc35d8f47d34d151194e3b12d7ceb79c19ef0) |
| `s06-g1-9cc43f3a` | `9cc43f3a3168344b3439f2edee8d245343f1d842` | [14838f986e81f34f0ca33017297628fc2fb8c832](https://github.com/hax/yuku/tree/14838f986e81f34f0ca33017297628fc2fb8c832) |
| `s06-g1-caa254bb` | `caa254bbd9b0dceef0efa1dac41823a88e56cec2` | [a50bddf6067ea48fb30ddef96b1f4ae70496ab53](https://github.com/hax/yuku/tree/a50bddf6067ea48fb30ddef96b1f4ae70496ab53) |
| `s06-g2-05c7b756` | `05c7b75679f7751b6d66ff97fbe45e6c7a0ada97` | [6d017c8825189e53553a15027d73ce68c4ff5160](https://github.com/hax/yuku/tree/6d017c8825189e53553a15027d73ce68c4ff5160) |
| `s06-g2-19585ee0` | `19585ee0a61d806d15b5e630b0296cd0ebcf360a` | [16597db775744ba2400b7059d0742b83deded37e](https://github.com/hax/yuku/tree/16597db775744ba2400b7059d0742b83deded37e) |
| `s06-g2-261e7ab6` | `261e7ab6777ed7fea9815c43160b6e2f9650c149` | [877933ca08ce49389ad9fb974fba65c47d8c3c0e](https://github.com/hax/yuku/tree/877933ca08ce49389ad9fb974fba65c47d8c3c0e) |
| `s06-g2-8251aaa7` | `8251aaa7c393f33a5e28f38b86680526c6553073` | [1202c1a81cd0146710b00faeb4722cd2db6e709f](https://github.com/hax/yuku/tree/1202c1a81cd0146710b00faeb4722cd2db6e709f) |
| `s06-g2-8ea0ac09` | `8ea0ac09d2a233644d6b863bc46573578951a883` | [4490d447731b850d584c7bf3149a9bf8d4239d28](https://github.com/hax/yuku/tree/4490d447731b850d584c7bf3149a9bf8d4239d28) |
| `s06-g2-b918ab9b` | `b918ab9bed04337c3dfbae70401d96dc8ead5eac` | [3f87a6e22391d64ae4c0fceac8752c9464a72fa9](https://github.com/hax/yuku/tree/3f87a6e22391d64ae4c0fceac8752c9464a72fa9) |
| `s06-g2-db45ae45` | `db45ae45b5f17109ad9c8c43c517715604f8bc64` | [63b629f98b02bed3d55fbaf532c0a5800122bbcd](https://github.com/hax/yuku/tree/63b629f98b02bed3d55fbaf532c0a5800122bbcd) |
| `s06-g2-f2db0113` | `f2db01138922bb277561c5b892018966e286a9cc` | [7820e997686153b859bc00490b4bf13693fd5f05](https://github.com/hax/yuku/tree/7820e997686153b859bc00490b4bf13693fd5f05) |
| `s06-newline-deferred-6f56bc39` | `6f56bc399cebc8a53c6463e1586e4689d9ca01a9` | [6f56bc399cebc8a53c6463e1586e4689d9ca01a9](https://github.com/hax/yuku/tree/6f56bc399cebc8a53c6463e1586e4689d9ca01a9) |
| `s06-rest-comma-062c0a6e` | `062c0a6e26cd62dffe13d4a4e51c2efe9c888ab7` | [50cf70a782a3b0514a8c114122f1a551fdc3e486](https://github.com/hax/yuku/tree/50cf70a782a3b0514a8c114122f1a551fdc3e486) |
| `s06-rest-comma-0a7191da` | `0a7191daa8f06d36a8df88f983ad892c9d71a8b6` | [e9fc34443e2ed4bae9a3d7b051f744023fcc1e8d](https://github.com/hax/yuku/tree/e9fc34443e2ed4bae9a3d7b051f744023fcc1e8d) |
| `s06-rest-comma-10841ae4` | `10841ae49e3331dda9b48b731af59b96c0dcd7a0` | [dca070f2452fc17c8f60d925ce4f3f60225dbca6](https://github.com/hax/yuku/tree/dca070f2452fc17c8f60d925ce4f3f60225dbca6) |
| `s06-rest-comma-19aefd5b` | `19aefd5bd0545a5f5544ec37da3b1efbee75270b` | [0274929469450e354020a3b64f9df37c29d58b72](https://github.com/hax/yuku/tree/0274929469450e354020a3b64f9df37c29d58b72) |
| `s06-rest-comma-587d5b62` | `587d5b629bbaf50b85505cfac8f476794b626a4d` | [03c1eb7d9673f6f0daca3e9ef90e678f6a9f0d37](https://github.com/hax/yuku/tree/03c1eb7d9673f6f0daca3e9ef90e678f6a9f0d37) |
| `s06-rest-comma-9f5e476a` | `9f5e476aa76899d56ef8fd5b5950bfc70ce2b362` | [9c06133e18b2de0bc4512b4ebb4d0a7039a0a416](https://github.com/hax/yuku/tree/9c06133e18b2de0bc4512b4ebb4d0a7039a0a416) |
| `s06-rest-comma-c9a82280` | `c9a8228041ccb964aac95f44310cd36c409f592d` | [4a394d8a63f3f38fc2daf3afaa2a426b44a987aa](https://github.com/hax/yuku/tree/4a394d8a63f3f38fc2daf3afaa2a426b44a987aa) |
| `s06-rest-comma-d47ff391` | `d47ff391273e9ae56cd89c4d2bbfa1808b1b2d8a` | [0a79a29244bf11e12b4acd5226985b1fdb977d97](https://github.com/hax/yuku/tree/0a79a29244bf11e12b4acd5226985b1fdb977d97) |
| `s06-rest-comma-d5f1a2c4` | `d5f1a2c42004d04722b9463e86e27d83f6158fa0` | [e1befebbffb777fcace798a46e8eabf3078bb801](https://github.com/hax/yuku/tree/e1befebbffb777fcace798a46e8eabf3078bb801) |
| `s06-rest-comma-f52160f6` | `f52160f67566c3854cc73cbab06312a31e723908` | [8c4e56573ffd40675989afc59bc0325ff6a8ab7b](https://github.com/hax/yuku/tree/8c4e56573ffd40675989afc59bc0325ff6a8ab7b) |
| `s06-rest-comma-fcdaaf24` | `fcdaaf24feaa17804040e92051fa415ff51f8b18` | [653ba9b7e32eecb6dcaa7e88cee81c20610ee8c1](https://github.com/hax/yuku/tree/653ba9b7e32eecb6dcaa7e88cee81c20610ee8c1) |
| `s06-u1-export-a72fa508` | `a72fa508b42342a00a8756134bf93bbc65b22f70` | [255d1d746b4e85746cc7968267241794646d1eda](https://github.com/hax/yuku/tree/255d1d746b4e85746cc7968267241794646d1eda) |
| `s06-u1-superseded-08a4f102` | `08a4f1026aa973962ec9a87b2d16a3d304075fd5` | [eede480637949ac79637e12ad63388fcddfa58da](https://github.com/hax/yuku/tree/eede480637949ac79637e12ad63388fcddfa58da) |
| `s06-u1-superseded-1715d495` | `1715d4953b49159081eaafb010ee26dcf33b93b6` | [0be87cc69f64c45ac9dd25552b74e9b97d356f86](https://github.com/hax/yuku/tree/0be87cc69f64c45ac9dd25552b74e9b97d356f86) |
| `s06-u1-superseded-287c407e` | `287c407eab26eed61d44b3970405000bd610057e` | [56385345c4e2c04a13fa9699427dab3458ab1e9c](https://github.com/hax/yuku/tree/56385345c4e2c04a13fa9699427dab3458ab1e9c) |
| `s06-u1-superseded-2db074cd` | `2db074cd6964288e18b40775be34d4f805ca30c3` | [c7cff455e0173881f9a64dfacad93170a486800d](https://github.com/hax/yuku/tree/c7cff455e0173881f9a64dfacad93170a486800d) |
| `s06-u1-superseded-7131924f` | `7131924f7064165088be46e5b25856e798d0412f` | [d06983d5f243e04e8d2ee33b880c88477c2b9f0d](https://github.com/hax/yuku/tree/d06983d5f243e04e8d2ee33b880c88477c2b9f0d) |
| `s06-u1-superseded-74b28bf2` | `74b28bf246eba206d36ddd74352b466f14b63601` | [5822b9f1529be9ebe84a9387328e9e44e4ce8dd8](https://github.com/hax/yuku/tree/5822b9f1529be9ebe84a9387328e9e44e4ce8dd8) |
| `s06-u1-superseded-ac40af30` | `ac40af30ebfd5ab65ccaeed13c0a2a362f3a917f` | [71f2dd68e421a751b37eacace8a104fe59a1ad28](https://github.com/hax/yuku/tree/71f2dd68e421a751b37eacace8a104fe59a1ad28) |
| `s06-u1-superseded-c3c569bc` | `c3c569bc784c1c40ed391bf03e3bc24519a022ae` | [53079ade573111e2763b3d1eceddf2143785808f](https://github.com/hax/yuku/tree/53079ade573111e2763b3d1eceddf2143785808f) |
| `s06-u1-superseded-ee4f247b` | `ee4f247b02af67a71bf48692f292ddce7b9367a2` | [0b4e218ee30dcb7e5b9dc995aab004fa114cfa45](https://github.com/hax/yuku/tree/0b4e218ee30dcb7e5b9dc995aab004fa114cfa45) |
| `s06-u1-superseded-f8081a6a` | `f8081a6a89bdd6475a65f7886962376243e5a41c` | [b946b70c796a41d7a80a1acff23758a69b553f25](https://github.com/hax/yuku/tree/b946b70c796a41d7a80a1acff23758a69b553f25) |
| `s07-direct-346b0588` | `346b0588eb1ae88e40f278ec987b1282605022c8` | [b1e2674e68db8c83fb2dfc849c8af03ae422018d](https://github.com/hax/yuku/tree/b1e2674e68db8c83fb2dfc849c8af03ae422018d) |
| `s07-direct-70c91cf6` | `70c91cf681af9bb9303eb1a689f392260270b79b` | [181ceff9620e82d096385f00ac4d1f1d4c1a7f4d](https://github.com/hax/yuku/tree/181ceff9620e82d096385f00ac4d1f1d4c1a7f4d) |
| `s07-direct-85865810` | `85865810a28feecd6a06c03a56b69512ca762ddf` | [462b410bfe726763cdda0fee304a860ce8712ee1](https://github.com/hax/yuku/tree/462b410bfe726763cdda0fee304a860ce8712ee1) |
| `s07-direct-8a7bd2b5` | `8a7bd2b579200b644b6c83f7dae27aa01ef4dbff` | [40139e41fef55006f316df4058879888b43432c7](https://github.com/hax/yuku/tree/40139e41fef55006f316df4058879888b43432c7) |
| `s07-direct-b431ecd4` | `b431ecd47c91173a71abd979262a52a6984fb643` | [ee3471b51a301e78519749238f474ff1c63346c8](https://github.com/hax/yuku/tree/ee3471b51a301e78519749238f474ff1c63346c8) |
| `s07-direct-e82fd87b` | `e82fd87bce99ea5d14aeb79ec30bba45c9e76c03` | [9f17dbf07a23b5531b22550cb72524264659d862](https://github.com/hax/yuku/tree/9f17dbf07a23b5531b22550cb72524264659d862) |
| `s07-interface-other-6e167a6b` | `6e167a6bb1e10d8dd6c8aa7a76b012b55a9f22c1` | [aeca94c3403346c780a0203b00945805a84af468](https://github.com/hax/yuku/tree/aeca94c3403346c780a0203b00945805a84af468) |
| `s07-key-50e805c0` | `50e805c0da3b10ec7faf6a57c43a2ca6d223056d` | [b9b41405fe13b30fb0bbb67db4993f49100d9cb8](https://github.com/hax/yuku/tree/b9b41405fe13b30fb0bbb67db4993f49100d9cb8) |
| `s07-key-64c2d8c1` | `64c2d8c197a9d3075ef8e66f208c7e78f93f924d` | [f1c266bfa5225138b5f772cdc1df60bae3b826b7](https://github.com/hax/yuku/tree/f1c266bfa5225138b5f772cdc1df60bae3b826b7) |
| `s07-key-fd5a5a35` | `fd5a5a3534aac96111a9bf3ff6d5703c2b0e07e3` | [840cad425eb28b4c28f65530907f4496543cb308](https://github.com/hax/yuku/tree/840cad425eb28b4c28f65530907f4496543cb308) |
| `s07-module-260156eb` | `260156eb5b4bce29aff8328e477edbe46ee718e9` | [072e859110af985a909f17baf5ea6cdf4171716d](https://github.com/hax/yuku/tree/072e859110af985a909f17baf5ea6cdf4171716d) |
| `s07-module-76593194` | `765931948b9f8e38eb23503a9b08359588aba7e1` | [12f8b4db02b204ccd801645207ad9ca0100e148e](https://github.com/hax/yuku/tree/12f8b4db02b204ccd801645207ad9ca0100e148e) |
| `s07-module-9268f97f` | `9268f97fe09006420230f49ceab97dedba873ad8` | [06b99724dfbfccd54a338d8fd37e98e936176952](https://github.com/hax/yuku/tree/06b99724dfbfccd54a338d8fd37e98e936176952) |
| `s07-module-aae5b6ad` | `aae5b6ad3562f7445e8ede11933523300507bdfb` | [b2ebe11e45f0bf397dac7049a93c0fd8de87c85b](https://github.com/hax/yuku/tree/b2ebe11e45f0bf397dac7049a93c0fd8de87c85b) |
| `s07-object-key-reference-c795b23e` | `c795b23e64322d274fe44da3400acc624147c4e3` | [c795b23e64322d274fe44da3400acc624147c4e3](https://github.com/hax/yuku/tree/c795b23e64322d274fe44da3400acc624147c4e3) |
| `s07-param-567366e8` | `567366e8c800769bfcc7689b7fd0f7401b409c46` | [3a11aae8f54b876e22d2394b95659db99a16190c](https://github.com/hax/yuku/tree/3a11aae8f54b876e22d2394b95659db99a16190c) |
| `s07-values-superseded-97f4dc08` | `97f4dc08b315c550051905bf86c8dbc5076f788a` | [2807e53538c41b3fe2903a376d105ab3483b9ed7](https://github.com/hax/yuku/tree/2807e53538c41b3fe2903a376d105ab3483b9ed7) |
| `s08-attributes-b275e9d8` | `b275e9d8a9e3f8e04a73fba748d77b107fb43a43` | [a2533329ce6feafd86f8c196e7a829bd6a772e96](https://github.com/hax/yuku/tree/a2533329ce6feafd86f8c196e7a829bd6a772e96) |
| `s08-attributes-c8c2c1a5` | `c8c2c1a58a6feab4fb66aa84bd3602ad6d45b9e7` | [7e188ffd4ea77db08254f036b3cc305d450ca8ad](https://github.com/hax/yuku/tree/7e188ffd4ea77db08254f036b3cc305d450ca8ad) |
| `s08-attributes-dec3098b` | `dec3098be318152f98d1f1ecbaf2df36a0ed947a` | [f55a24e0505602ad930963ae63c281515d631d95](https://github.com/hax/yuku/tree/f55a24e0505602ad930963ae63c281515d631d95) |
| `s08-r07-reference-9a097f65` | `9a097f65b986fe7f1e6db837dbb6e56439f28318` | [9a097f65b986fe7f1e6db837dbb6e56439f28318](https://github.com/hax/yuku/tree/9a097f65b986fe7f1e6db837dbb6e56439f28318) |
| `s08-rest-order-deferred-d8ab91e2` | `d8ab91e2fa429eb17c533aaca527c6a41e982fbf` | [d8ab91e2fa429eb17c533aaca527c6a41e982fbf](https://github.com/hax/yuku/tree/d8ab91e2fa429eb17c533aaca527c6a41e982fbf) |

## 未提交的独立补丁

包括原字节补丁、两份早期设计的伪 diff 摘录，以及不带无关私有祖先的两个旧 fork 末提交差分；不保证能在最新主线直接应用。上述 `draft-…-staged` 和 `draft-…-working` 则是工作树分层快照。

- [drafts/s06-g1-old-fork-e24113f2.patch](drafts/s06-g1-old-fork-e24113f2.patch) — `s06-g1-old-fork-e24113f2 (base 20b93ed5b377d88d0c6c92c9160bdcf5b2a9d106)`
- [drafts/s06-g1-old-fork-673bcd9b.patch](drafts/s06-g1-old-fork-673bcd9b.patch) — `s06-g1-old-fork-673bcd9b (base 67d87bc853d31965f889fd7f97bd3ec2ddac8a66)`
- [drafts/heritage-root-paren-proposed-v2.patch](drafts/heritage-root-paren-proposed-v2.patch) — `draft-heritage-root-paren-proposed-v2`
- [drafts/heritage-root-paren-proposed-v3.patch](drafts/heritage-root-paren-proposed-v3.patch) — `draft-heritage-root-paren-proposed-v3`
- [drafts/heritage-root-paren-proposed.patch](drafts/heritage-root-paren-proposed.patch) — `draft-heritage-root-paren-proposed`
- [drafts/rest-trailing-comma-draft-v3.patch](drafts/rest-trailing-comma-draft-v3.patch) — `draft-rest-trailing-comma-draft-v3`
- [drafts/rest-trailing-comma-draft-v4.patch](drafts/rest-trailing-comma-draft-v4.patch) — `draft-rest-trailing-comma-draft-v4`
- [drafts/rest-trailing-comma-draft-v5.patch](drafts/rest-trailing-comma-draft-v5.patch) — `draft-rest-trailing-comma-draft-v5`
- [drafts/rest-trailing-comma-draft-v6.patch](drafts/rest-trailing-comma-draft-v6.patch) — `draft-rest-trailing-comma-draft-v6`
- [drafts/rest-trailing-comma-draft-v7.patch](drafts/rest-trailing-comma-draft-v7.patch) — `draft-rest-trailing-comma-draft-v7`
- [drafts/rest-trailing-comma-draft.patch](drafts/rest-trailing-comma-draft.patch) — `draft-rest-trailing-comma-draft`
- [drafts/rest-trailing-comma-tests-v3.patch](drafts/rest-trailing-comma-tests-v3.patch) — `draft-rest-trailing-comma-tests-v3`
- [drafts/rest-trailing-comma-tests-v4.patch](drafts/rest-trailing-comma-tests-v4.patch) — `draft-rest-trailing-comma-tests-v4`
- [drafts/rest-trailing-comma-tests-v5.patch](drafts/rest-trailing-comma-tests-v5.patch) — `draft-rest-trailing-comma-tests-v5`
- [drafts/rest-trailing-comma-tests-v6-final.patch](drafts/rest-trailing-comma-tests-v6-final.patch) — `draft-rest-trailing-comma-tests-v6-final`
- [drafts/rest-trailing-comma-tests-v6.patch](drafts/rest-trailing-comma-tests-v6.patch) — `draft-rest-trailing-comma-tests-v6`
- [drafts/rest-trailing-comma-tests-v7.patch](drafts/rest-trailing-comma-tests-v7.patch) — `draft-rest-trailing-comma-tests-v7`
- [drafts/rest-trailing-comma-tests.patch](drafts/rest-trailing-comma-tests.patch) — `draft-rest-trailing-comma-tests`
- [drafts/stage6-js-cover-function-body-guard.patch](drafts/stage6-js-cover-function-body-guard.patch) — `draft-stage6-js-cover-function-body-guard`
- [drafts/stage8-import-attributes-cold-checkpoint-review.patch](drafts/stage8-import-attributes-cold-checkpoint-review.patch) — `draft-stage8-import-attributes-cold-checkpoint-review`
- [drafts/stage8-import-attributes-cold-checkpoint.patch](drafts/stage8-import-attributes-cold-checkpoint.patch) — `draft-stage8-import-attributes-cold-checkpoint`
- [drafts/stage8-import-attributes-local-v3.patch](drafts/stage8-import-attributes-local-v3.patch) — `draft-stage8-import-attributes-local-v3`
- [drafts/stage8-import-attributes-local-v4.patch](drafts/stage8-import-attributes-local-v4.patch) — `draft-stage8-import-attributes-local-v4`
- [drafts/stage8-r07-js-enum-narrow.patch](drafts/stage8-r07-js-enum-narrow.patch) — `draft-stage8-r07-js-enum-narrow`
- [drafts/stage8-import-attributes-local-draft.md](drafts/stage8-import-attributes-local-draft.md) — `draft-stage8-import-attributes-local-draft`
- [drafts/stage8-import-attributes-local-draft-v2.md](drafts/stage8-import-attributes-local-draft-v2.md) — `draft-stage8-import-attributes-local-draft-v2`
- [drafts/recovery-parameter-modifiers-draft-633f12a8.patch](drafts/recovery-parameter-modifiers-draft-633f12a8.patch) — `draft-recovery-parameter-modifiers-draft-633f12a8`
- [drafts/error-prefix-cold-relex-650-instrumented.patch](drafts/error-prefix-cold-relex-650-instrumented.patch) — `draft-error-prefix-cold-relex-650-instrumented`

## 清理前的补充工作层

在对应公开基线上用 `git apply` 应用差分即可恢复；两份运行计数补丁相同，但对应的基线不同。

- **继承项早期工作层，另存当时未提交差分**：基线 [85ef6a4218](https://github.com/hax/yuku/tree/85ef6a4218b3183e4aa7b1f982f730baef561733)；[差分](drafts/wt-heritage-impl.diff)，SHA-256 `11c0579980b0db7ce2f23cc9ccce54827ff6c9b4824ac03929cd1c5d80a31e49`。
- **参数修饰符草稿的解码器工作层**：基线 [c932b349c0](https://github.com/hax/yuku/tree/c932b349c03a6b3e8e1a15cf388d61cbbdc4558e)；[差分](drafts/wt-recovery-modifiers-draft.diff)，SHA-256 `8ff0784ec916a145398e0a89f75663f9c5ac5fe7f6aaf910e8791d4b60f4482a`。
- **修饰符读取计数对照，非发布实现**：基线 [b807410fa5](https://github.com/hax/yuku/tree/b807410fa5de74f74d0ec644cd9f8997f8923418)；[差分](drafts/wt-consume-metrics-old.diff)，SHA-256 `63a0b78862e3df1eaa8929f5188b5d119b32b10921f322ed2e1da4d03ce721e4`。
- **静态修饰符计数对照：与上一差分字节一致，但基线不同**：基线 [59515de50d](https://github.com/hax/yuku/tree/59515de50deb98f1043bd5c8cfbd434a786558c8)；[差分](drafts/wt-consume-metrics-old.diff)，SHA-256 `63a0b78862e3df1eaa8929f5188b5d119b32b10921f322ed2e1da4d03ce721e4`。
