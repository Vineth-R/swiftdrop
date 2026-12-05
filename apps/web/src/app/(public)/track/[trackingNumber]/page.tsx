import type { Metadata } from 'next';

import { TrackingView } from '../../../../components/tracking/tracking-view';

export const metadata: Metadata = { title: 'Track a parcel — SwiftDrop' };

/**
 * The shareable form of public tracking (/track/SDK7M2Q9XP4). It lives in the
 * public route group, so it never asks for a session: the tracking number in
 * the path is the only thing needed, and the same URL survives a refresh.
 */
export default async function TrackNumberPage({
  params,
}: {
  params: Promise<{ trackingNumber: string }>;
}) {
  const { trackingNumber } = await params;
  return <TrackingView trackingNumber={trackingNumber} />;
}
