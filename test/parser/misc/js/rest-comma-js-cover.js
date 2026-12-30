// Only a committed non-async JS cover arrow recovers its final rest comma.
const direct = (...xs,) => xs.length;
const bodyError = (...xs,) => x[];

// This nested arrow remains on the parent path inside the outer async trial.
const outer = async (a) => {
  const nested = (...ys,) => ys.length;
  return nested(a);
};

// An async call's arguments are also parsed under a rollback-capable cover.
async(a, (...rest,) => rest);
