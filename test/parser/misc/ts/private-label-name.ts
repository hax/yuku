x: {
  break #x;
  break x;
}
outer: for (;;) {
  continue #x;
  continue outer;
  break #x;
  break
  #x;
}
