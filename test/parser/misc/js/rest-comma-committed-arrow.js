// Only a committed non-async JS cover arrow recovers its final rest comma.
const direct = (...xs,) => xs.length;

// This inner arrow is still parsed inside the outer async arrow's trial.
const outer = async (a) => {
  const nested = (...ys,) => ys.length;
  return nested(a);
};
