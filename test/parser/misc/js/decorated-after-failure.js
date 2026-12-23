function afterSkippedTokens() {
    throw ;
    @dec class C {}
}

function alreadyAtDecorator() {
    throw
    @dec
    class D {}
}

function nested(flag) {
    if (flag) {
        throw ;
        @dec class E {}
        let afterNested = 1;
    }
}

function badAtDoesNotSpin() {
    throw ;
    @#
    let afterBadAt = 1;
}

throw ;
@dec class TopLevel {}

throw ;
@#
