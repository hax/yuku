class Boundaries {
  public static [computed] = 1;
  static [computed]() {}
  get [computed]() { return 1; }
  static {}
  static /* before block */ {}
  static
  nextLine;
  get
  *gen() {}
}

class KeyBoundaries {
  static static field;
  public private field;
  accessor static field;
  get *gen() {}
  set *gen(value) {}
  st\u0061tic escaped = 1;
  public
  lineBreak = 2;
}

class LexicalError {
  static "unterminated;
}
