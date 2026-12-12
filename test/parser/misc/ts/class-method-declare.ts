class DeclaredMethod {
  declare m(): void;
}

class CommentBeforeMethod {
  // declare
  m(): void;
}

class CommentAfterModifier {
  public /* declare */ m(): void;
}

class LineCommentAfterModifier {
  static
  // declare
  m(): void;
}

class CommentBeforeBody {
  public /* declare */ m(): void {}
}

class CommentInsideOverloadSet {
  m(a: string): void;
  // declare
  m(a: number): void;
  m(a: string | number): void {}
}

class PlainOverloads {
  m(a: string): void;
  m(a: number): void;
  m(a: string | number): void {}
}
