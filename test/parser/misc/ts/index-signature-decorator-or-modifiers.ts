class StaticIndex {
  static [k: string]: number;
}

class ReadonlyIndex {
  readonly [k: string]: number;
}

class OrderedIndex {
  static readonly [k: string]: number;
  readonly static [k: string]: number;
  public static readonly [k: string]: number;
}

class DecoratedIndex {
  @a static [k: string]: number;
  static @b [k: string]: number;
  @c static @d [k: string]: number;
}

class IndexLineBoundaries {
  static
  [n: number]: number;
  readonly
  [s: string]: number;
}

interface InterfaceIndex {
  readonly [k: string]: number;
  [k: string]: number;
  readonly
  [s: string]: number;
}

type TypeLiteralIndex = { readonly [k: string]: number; [k: string]: number };
