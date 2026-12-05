-- The demo seed numbered its six parcels SDKDEMO0000001 to SDKDEMO0000006.
-- Those are fourteen characters, and public tracking accepts only SDK or SDN
-- followed by eight, so none of them could be tracked. Shorten exactly those
-- six to SDKDEMO0001 to SDKDEMO0006. No other row matches, and a database
-- without demo data is unchanged.
UPDATE parcel.parcels AS p
   SET tracking_number = 'SDKDEMO' || right(p.tracking_number, 4)
 WHERE p.tracking_number ~ '^SDKDEMO000000[1-6]$'
   AND NOT EXISTS (
       SELECT 1
         FROM parcel.parcels AS other
        WHERE other.tracking_number = 'SDKDEMO' || right(p.tracking_number, 4));
