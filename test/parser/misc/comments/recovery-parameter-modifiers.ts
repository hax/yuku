function between(private /*c*/ readonly x: number) {}
function leading(/*c*/ private x: number) {}
function trailing(private x: number /*c*/) {}
function decorated(@dec /*c*/ private x: number) {}
function thisComment(private /*c*/ this: T) {}
