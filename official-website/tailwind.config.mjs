/** @type {import('tailwindcss').Config} */
export default {
  content: ['./src/**/*.{astro,html,js,jsx,md,mdx,ts,tsx}'],
  darkMode: 'media',
  theme: {
    extend: {
      colors: {
        accent: {
          DEFAULT: '#0A84FF',
          soft: 'rgba(10, 132, 255, 0.14)',
        },
      },
    },
  },
  plugins: [],
};
