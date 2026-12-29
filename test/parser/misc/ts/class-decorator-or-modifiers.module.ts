@a export class Legal {
  @b public static readonly x: number = 1;
  @c async m() {}
  @d get g() { return 1; }
  @e accessor p = 0;
}

export @f class ExportedAfter {}

export default @g class Defaulted {}


class Boundaries {
  static
  @j m() {}
  static /* x
  */ @k n() {}
  readonly
  q;
  get
  *gen() { yield 1; }
  static
  {}
  async
  @l z;
}
