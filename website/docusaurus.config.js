const pages = new URL(process.env.PAGES_URL || 'https://danbradbury.github.io/packview.vim/');

module.exports = {
  title: 'Packview',
  tagline: 'Plugin management for Vim',
  url: pages.origin,
  baseUrl: pages.pathname.replace(/\/?$/, '/'),
  trailingSlash: true,
  favicon: 'logo.svg',
  staticDirectories: ['../assets'],
  onBrokenLinks: 'throw',
  presets: [['classic', {
    docs: {routeBasePath: '/', sidebarPath: './sidebars.js'},
    blog: false,
    theme: {customCss: './src/custom.css'},
  }]],
  themeConfig: {
    navbar: {
      title: 'Packview',
      logo: {alt: '', src: 'logo.svg'},
      items: [
        {type: 'docSidebar', sidebarId: 'guide', label: 'Documentation', position: 'left'},
        {href: 'https://github.com/DanBradbury/packview.vim', label: 'GitHub', position: 'right'},
      ],
    },
    prism: {additionalLanguages: ['vim', 'powershell', 'bash']},
  },
};
