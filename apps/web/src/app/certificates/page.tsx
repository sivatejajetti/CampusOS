import { Award } from 'lucide-react';
import { DashboardShell } from '@/components/dashboard/dashboard-shell';
import { SectionPlaceholder } from '@/components/dashboard/section-placeholder';

export default function CertificatesPage() {
  return (
    <DashboardShell title="Certificates">
      <SectionPlaceholder
        title="Certificates"
        description="Issue, track, revoke, and verify tamper-evident participation credentials."
        emptyTitle="No certificates issued yet"
        emptyDescription="Batch PDF certificate generation, public verification codes, integrity seals, and revocation controls will be available here."
        icon={Award}
      />
    </DashboardShell>
  );
}
