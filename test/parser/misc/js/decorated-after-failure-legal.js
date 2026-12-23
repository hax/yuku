@dec class Top {}

x
@dec class AfterAsi {}

function legalReturn() {
    @dec class Inside {}
    return
    @dec class AfterReturn {}
}

function legalReturnValue() {
    return x
    @dec class AfterReturnValue {}
}

function legalThrowValue() {
    throw x
    @dec class AfterThrowValue {}
}

class Container {
    @dec method() {}
}
