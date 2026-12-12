// 合法的修饰符顺序：没有任何诊断。
export declare class A {}
export abstract class B { abstract m(): void; }
export declare abstract class C { abstract m(): void; }
declare abstract class D { abstract m(): void; }
abstract declare class E { abstract m(): void; }
declare class F {}
abstract class G { abstract m(): void; }
