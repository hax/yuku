// An implementation cannot be declared in ambient contexts (TS1183), and an
// ambient class field cannot have an initializer (TS1039).
declare class Ambient {
  m() { }
  get p() { return 1; }
  set q(v) { }
  constructor() { }
  x = 1;
  readonly y = 1;
}

// A `declare` on a class element other than a field reports TS1031, and makes the
// method ambient, but not an accessor or a constructor.
class Plain {
  declare m() { }
  declare get g() { return 1; }
  declare set s(v: number) { }
  declare constructor() { }
  declare x = 1;
}

// A parameter property declares a field, which only a constructor implementation
// can do (TS2369).
declare class Bodyless {
  constructor(private x: number);
  m(private y: number): void;
}
