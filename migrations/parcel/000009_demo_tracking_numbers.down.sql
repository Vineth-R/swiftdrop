-- Restore the six demo parcels' previous numbers.
UPDATE parcel.parcels AS p
   SET tracking_number = 'SDKDEMO000' || right(p.tracking_number, 4)
 WHERE p.tracking_number ~ '^SDKDEMO000[1-6]$'
   AND NOT EXISTS (
       SELECT 1
         FROM parcel.parcels AS other
        WHERE other.tracking_number = 'SDKDEMO000' || right(p.tracking_number, 4));
