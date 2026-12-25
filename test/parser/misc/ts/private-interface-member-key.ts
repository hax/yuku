interface I {
  /*lead*/ #m<T>(x: T): T; // tail
  #p?: number;
  readonly #r: string;
  x: number;
}
interface J {
  readonly #rm(): void;
  y: number;
}
