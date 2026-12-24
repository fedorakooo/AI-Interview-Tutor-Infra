# The reverse proxy that holds the certificate decides about Strict-Transport-Security. Next.js writes scripts into its
# pages, so the policy does not restrict script-src.
add_header X-Content-Type-Options nosniff always;
add_header X-Frame-Options DENY always;
add_header Referrer-Policy strict-origin-when-cross-origin always;
add_header Permissions-Policy "camera=(), microphone=(self), geolocation=()" always;
add_header Cross-Origin-Opener-Policy same-origin always;
add_header Content-Security-Policy "base-uri 'self'; frame-ancestors 'none'; form-action 'self'; object-src 'none'" always;
