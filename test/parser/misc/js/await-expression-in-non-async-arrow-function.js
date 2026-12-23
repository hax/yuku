const execute = (promise) => {
  await promise;
};

function read() {
  return await work();
}

function literals() {
  await 1;
  await "text";
  await new Thing();
  await typeof value;
  await import("mod");
}

const fallback = (x = await work()) => x;
