/**
 * "12 Temple Road, Colombo": a street line with its city. A merchant's saved
 * address may already end with the city, which is then not written twice.
 */
export function placeLine(
  address?: string | null,
  city?: string | null,
): string {
  const street = address?.trim() ?? '';
  const town = city?.trim() ?? '';
  const lastPart = street.split(',').at(-1)?.trim() ?? '';
  if (!town || lastPart.toLowerCase() === town.toLowerCase()) return street;
  return street ? `${street}, ${town}` : town;
}
