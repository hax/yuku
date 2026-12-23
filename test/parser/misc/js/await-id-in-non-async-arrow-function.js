const execute = (promise) => {
  await;
};

function reads() {
  await(x);
  await + x;
  await.x;
  await[x];
  await`x`;
  return await => x;
}

function asi() {
  return await
  work();
}

function loops() {
  for (await of xs) {}
  for (await in xs) {}
}

const paren = (await) => await(x);
const defaultParam = (await = work()) => await(x);
const defaultAwait = (x = await) => x;
const defaultPlus = (x = await + 1) => x;
const defaultCall = (x = await(x)) => x;
