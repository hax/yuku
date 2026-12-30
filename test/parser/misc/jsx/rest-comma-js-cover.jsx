// JSX expression containers and attributes participate in JS cover decisions.
const element = (...xs,) => <X items={xs} />;
const attribute = <Box render={(...xs,) => <X/>} />;
const child = <div>{((...xs,) => xs)}</div>;
const fragment = <>{((...xs,) => xs)}</>;

const asyncFallback = async (a) => (...xs,) => <Y/>;
async(a, (...xs,) => xs);
