
Deno.serve((_req) => {
  return new Response(
    JSON.stringify({
      serverTime: new Date().toISOString(),
    }),
    {
      status: 200,
      headers: { "Content-Type": "application/json" },
    },
  );
});
