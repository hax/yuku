function first() {
    switch (k) {
        case 1:
            throw ;
            @dec class C {}
            break;
    }
    const after = 1;
}

function second() {
    switch (k) {
        case 1:
            throw
            @dec class D {}
        case 2:
            ok();
    }
}

function nested() {
    switch (k) {
        case 1:
            switch (m) {
                case 2:
                    throw ;
                    @dec class Inner {}
                    break;
            }
            let afterNested = 1;
            break;
    }
    const afterOuter = 2;
}

export const top = 3;
