// #34：用 `module` 关键字声明命名空间要换成 `namespace`（TS1540），点分名每一段各报一条。
module Legacy {}                             // tsc: TS1540
declare module LegacyAmbient {}              // tsc: TS1540
module Legacy.Dotted {}                      // tsc: TS1540 and TS1540

namespace Modern {}                          // tsc: silent
namespace Nested {
  module Inner {}                            // tsc: TS1540
}

declare module "quoted" {}                   // tsc: silent -- 引号名是 ambient module
