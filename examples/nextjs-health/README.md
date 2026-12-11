# Add Apple Watch data to an existing Next.js app

Copy the included `app/health` folder into the App Router directory of your Next.js application (often `src/app`). Start your normal dev server and open `/health`. With both variables below unset, the page shows synthetic steps and sleep without a phone or database. It uses Next.js and React only.

## Read your own records

1. [Set up the PulsHealth stack and pair the iPhone app](../../docs/setup.md). Grant access to Steps and Sleep, sync a known day, and enable the daily all-device step sum.
2. Run this example privately on localhost, or put the route behind your application's owner-only authorization **before** enabling live data. Every visitor who can load this page can read the server-selected person's records. The example uses the API's default user.
3. Set `PULS_API_BASE_URL` and `PULS_API_TOKEN` in the Next.js server's local environment. Use the read token and private product API address from the [API guide](../../docs/api.md), with HTTPS when crossing a network. Keep credentials out of client code and NEXT_PUBLIC variables. Restart the dev server.
4. Compare a completed day with the iPhone. The page fetches both endpoints on the server each time it renders and refreshes every minute while visible. New values appear after the phone syncs. Daily step totals follow the API's assigned day. Each sleep session appears on its wake date, so a date may appear more than once.

A 401 indicates a rejected read token. Empty lists mean the selected account has no matching records in the window. Review sync coverage and daily aggregate settings before interpreting a gap.
