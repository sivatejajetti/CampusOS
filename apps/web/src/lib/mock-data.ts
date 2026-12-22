export type NavIconKey =
  | 'overview'
  | 'events'
  | 'clubs'
  | 'students'
  | 'certificates'
  | 'analytics'
  | 'settings';

export interface NavItem {
  label: string;
  href: string;
  icon: NavIconKey;
}

export const navItems: NavItem[] = [
  { label: 'Overview', href: '/', icon: 'overview' },
  { label: 'Events', href: '/events', icon: 'events' },
  { label: 'Clubs', href: '/clubs', icon: 'clubs' },
  { label: 'Students', href: '/students', icon: 'students' },
  { label: 'Certificates', href: '/certificates', icon: 'certificates' },
  { label: 'Analytics', href: '/analytics', icon: 'analytics' },
  { label: 'Settings', href: '/settings', icon: 'settings' },
];

export interface StatMetric {
  id: string;
  label: string;
  value: string;
  change: string;
  icon: 'events' | 'students' | 'clubs' | 'certificates';
}

export const overviewStats: StatMetric[] = [
  {
    id: 'total-events',
    label: 'Total Events',
    value: '24',
    change: '+4 this month (sample)',
    icon: 'events',
  },
  {
    id: 'registered-students',
    label: 'Registered Students',
    value: '1,482',
    change: '+128 this week (sample)',
    icon: 'students',
  },
  {
    id: 'active-clubs',
    label: 'Active Clubs',
    value: '18',
    change: '3 departments (sample)',
    icon: 'clubs',
  },
  {
    id: 'certificates-issued',
    label: 'Certificates Issued',
    value: '635',
    change: '98% verified (sample)',
    icon: 'certificates',
  },
];

export type EventStatusLabel = 'Published' | 'Completed' | 'Draft';

export interface SampleEvent {
  id: string;
  title: string;
  club: string;
  date: string;
  venue: string;
  registered: number;
  capacity: number;
  status: EventStatusLabel;
}

export const recentEvents: SampleEvent[] = [
  {
    id: 'evt-1',
    title: 'Annual Robotics Showcase',
    club: 'Robotics Club',
    date: 'Jan 18, 2027',
    venue: 'Innovation Hall A',
    registered: 142,
    capacity: 160,
    status: 'Published',
  },
  {
    id: 'evt-2',
    title: 'Cloud & AI Workshop',
    club: 'CS Society',
    date: 'Jan 12, 2027',
    venue: 'Auditorium B',
    registered: 198,
    capacity: 200,
    status: 'Completed',
  },
  {
    id: 'evt-3',
    title: 'Winter Design Sprint',
    club: 'Design Collective',
    date: 'Jan 25, 2027',
    venue: 'Studio Lab 3',
    registered: 54,
    capacity: 80,
    status: 'Published',
  },
  {
    id: 'evt-4',
    title: 'Campus Cultural Night',
    club: 'Music & Arts Guild',
    date: 'Feb 04, 2027',
    venue: 'Main Amphitheatre',
    registered: 0,
    capacity: 400,
    status: 'Draft',
  },
];

export interface QuickAction {
  id: string;
  title: string;
  description: string;
  icon: 'create-event' | 'add-club' | 'qr-checkin' | 'issue-certs';
}

export const quickActions: QuickAction[] = [
  {
    id: 'create-event',
    title: 'Create Event',
    description: 'Publish a workshop, seminar, or campus fest.',
    icon: 'create-event',
  },
  {
    id: 'add-club',
    title: 'Register Club',
    description: 'Add a student society and assign club leads.',
    icon: 'add-club',
  },
  {
    id: 'qr-checkin',
    title: 'Open QR Scanner',
    description: 'Verify attendee tickets at the event gate.',
    icon: 'qr-checkin',
  },
  {
    id: 'issue-certs',
    title: 'Issue Certificates',
    description: 'Generate verifiable participation credentials.',
    icon: 'issue-certs',
  },
];
