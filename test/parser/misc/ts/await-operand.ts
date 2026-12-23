function generic() {
  return await work<T>();
}

function casts() {
  return await x as any;
}

function satisfies() {
  return await x satisfies any;
}

function operators() {
  await in x;
  await instanceof X;
  await<T>(x);
}

function reading() {
  return await as any;
}

const fallback = (x = await work()) => x;
