// Explicit statement ends keep a ThrowStatement with a zero-width missing
// argument; the normal statement list continues with the following token.
throw ;
const afterMissing = 1;

function inFunction() {
  throw ;
  afterFunction();
}

function nestedBlock() {
  if (condition) {
    {
      throw ;
      afterBlock();
    }
  }
}

function inSwitch() {
  switch (key) {
    case 1:
      throw ;
      afterCase();
      break;
    case 2:
      throw ;
    default:
      afterDefault();
  }
}

// A line break after throw reports the original error at the next token, ends
// the ThrowStatement at the keyword, and leaves that token for its own statement.
function nextTokenIsDecorated() {
  throw
  @dec class Decorated {}
  afterDecorated();
}

function nextTokenIsNotDecorated() {
  throw
  nextStatement();
}

function nextTokenStartsCase() {
  switch (key) {
    case 1:
      throw
      case 2:
        afterCase();
  }
}

function nextTokenIsSemicolon() {
  throw
  ;
  afterSemicolon();
}

function nextTokenClosesBlock() {
  throw
}

throw /*c*/ ;
throw // c
nextComment();

function badTokenAfterSemicolon() {
  throw ; @#
  let afterBadToken = 1;
}

function badTokenAfterLineBreak() {
  throw
  @#
  let afterLineBreak = 1;
}

// Legal forms keep their real argument and its normal return.
function legal() {
  throw value;
  return;
}

function missingBeforeBrace() {
  throw }
