const allowedMethods = "GET, OPTIONS";
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": allowedMethods,
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

Deno.serve((request: Request): Response => {
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }

  if (request.method !== "GET") {
    return Response.json(
      { success: false, error: "Method not allowed" },
      { status: 405, headers: { ...corsHeaders, Allow: allowedMethods } },
    );
  }

  return Response.json(
    {
      success: true,
      service: "CareNest Backend",
      version: "0.1.0",
      status: "healthy",
    },
    { status: 200, headers: { ...corsHeaders, "Cache-Control": "no-store" } },
  );
});
