// JSX expression bodies and embedded arrows use the JS sole-first-spread slice.
const view = (...xs,) => <X items={xs} />;
const attr = <Box render={(...xs,) => <Y/>} />;
const child = <div>{((...xs,) => xs)}</div>;

// These remain on the 650 parent path.
const nonFinal = (...xs, y) => y;
const blockBody = (...xs,) => { return <X/>; };
