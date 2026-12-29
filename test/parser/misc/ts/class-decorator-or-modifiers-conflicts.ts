class StaticStaticField {
  static static
  x = 1;
}

class StaticStaticMethod {
  static static /*
  */ work() {}
}

class StaticStaticIndex {
  static static
  [x: string]: number;
}

class StaticStaticComputed {
  static static
  [x]() {}
}

class AccessorStaticConflict {
  accessor static
  x = 1;
}

class AccessorGetConflict {
  accessor get
  work() {}
}

class UnsupportedIndex {
  static @a [x: string]: number;
}

class UnsupportedBlock {
  static @a {}
}

class DecorableIndex {
  @a static [x: string]: number;
}

class DecorableBlock {
  @a static {}
}

class AsyncBlockLike {
  async x {}
}

class AsyncStaticBlockLike {
  async static {}
}
